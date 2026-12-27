# Hito 17b — Escritorio con almacenamiento persistente

Perfil nuevo `nano-persistent.elf` para QEMU virt-8.2, AArch64/Zig 0.15.2.
Mantiene `nano-apps.elf` RAM y `nano-storage.elf` de serie como
diagnóstico. No es un sistema de propósito general todavía.

```text
EL0: compositor <--- IPC estrella ---> editor, calculadora, explorador
                     | (editor/explorador: SVC 1,3..6)
EL1: validar rol y origen; salir del vector a coordinador
                     | rama del proceso aún activa; IRQ enmascaradas
                     v
            ABI VFS existente / tabla FAT por dueño
                     |
             FAT16 + caché H17a
                     |
              VirtIO Block (1 página DMA)
                     |
             imagen temporal FAT16 4 MiB
```

El compositor conserva GPU, regiones modificadas, foco e IPC; no se
comunica directamente con disco. Calculadora no recibe acceso VFS.
Explorador solo lectura y listado; editor lectura/escritura restringida
por FAT16. FDs privados por proceso, cierre en reaper. Sin nueva ABI.
No ejecutar I/O de disco durante el vector: SVC autorizada se guarda
en frame y se resuelve en coordinador EL1 con rama todavía publicada.
Los punteros son comprobados por la misma Window; offset de lectura
solo se confirma tras copiar a usuario. I/O sin multitarea simultánea
ni IRQ de disco; siguen las limitaciones de H16/H17a. DMA y MMIO
comprobados como inaccesibles desde todos los procesos.

## Nota fija

El editor carga `/note.txt` cuando existe y tiene exactamente 16 B ASCII
imprimibles, elimina espacios finales visualmente, deja escribir hasta
16 caracteres y guarda con F2 (rellena espacios). No se crea ni trunca
el archivo; guarda los 16 B por RMW y FLUSH. F5 del explorador lista,
flechas y Enter muestran la selección. TAB cambia foco y Esc sale de
los cuatro ELF y devuelve DMA después de confirmar reset. En modo
RO, F2 muestra SAVE ERROR y los bytes no cambian. F9 en editor y F10
en calculadora son sondas explícitas de aislamiento (no funcionalidad
de usuario final). No hay journaling ni garantía de corte de energía.

## Demostración

```sh
zig build persistent
zig build persistent-image
zig build test --summary all
zig build test -Doptimize=Debug --summary all
```

El demo elimina su imagen temporal al cerrar QEMU. Para conservar una
imagen **desechable recién creada**, no usar discos físicos ni datos
reales:

```sh
python3 tests/make_fat16.py demo.img
qemu-system-aarch64 -machine virt-8.2,virtualization=off,secure=off,gic-version=2 \
  -cpu cortex-a53 -smp 1 -m 8M -nic none -monitor none -serial stdio \
  -global virtio-mmio.force-legacy=false \
  -device virtio-gpu-device -device virtio-keyboard-device -device virtio-mouse-device \
  -drive if=none,id=persist,format=raw,cache=writeback,file=demo.img \
  -device virtio-blk-device,drive=persist -kernel zig-out/bin/nano-persistent.elf
```

## Verificación prevista

QMP compara pantalla completa con un oráculo independiente. Cuatro
arranques por configuración: guardar nota acortada/alterada y leer
en explorador, reiniciar y ver nota restaurada en editor, bloquear
escritura RO, rechazar FAT incoherente antes de crear GPU/procesos.
Comparar todos los bytes de la imagen (solo intervalo del archivo
puede cambiar); contador de una escritura y FLUSH. EFAULT de lectura
y escritura, NoSpace, longitud inválida y CREATE/TRUNCATE rechazados,
fallo de calculadora aislado y fallo de editor con FD abierto (reaper).
Comprobar todas las páginas recuperadas y reloj activo. Matriz
ReleaseSmall/Debug 32/64 MiB más ReleaseSmall 8 MiB en CI.
Pruebas nativas de nota y oráculos Python. CI pendiente.
