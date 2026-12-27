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

## Verificación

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
Pruebas nativas de nota y oráculos Python.

## Resultados

[CI #79](https://github.com/Dekeitt/nano-os/actions/runs/52169265289), commit `40976600e75deb5b0485fff4e546807f93be0c21`:
success. 37/37 Python, 74/74 Zig y 120/120 pasos por modo.
68 arranques de regresión en total (20 del nuevo perfil), 42 arranques
del benchmark H17a. Cinco configuraciones: 32/64 MiB Small/Debug,
8 MiB Small. 110 capturas exactas del perfil persistente (22 por
configuración), idéntica imagen del disco en todas:

| Sesión | Capturas | Lecturas | Escrituras | FLUSH | SVC archivo (sin listado) |
|---|---:|---:|---:|---:|---:|
| Guardar | 9 | 7 | 1 | 1 | 14 |
| Reinicio | 6 | 5 | 0 | 0 | 10 |
| Solo lectura | 7 | 5 | 0 | 0 | 10 |
| FAT corrupta | 0 | 4 | 0 | 0 | 0 |

Nota original `ORIGINAL NOTE   ` → `ORIGINAL NOTX   `. Comparación
de los 4.194.304 B en host, solo se permite el intervalo de 16 B en LBA 74.
SHA-256 final idéntico en las cinco combinaciones:
`e3a2ecb2e9a7f85b19cff1551a6c561f26a2b3f9ddfda8145226408e2d448626`.
Cinco fallos selectivos de calculadora al guardar y cinco de editor
tras reinicio, cada editor recupera un FD abierto. Resto sale con 0.
En guardado: 14 denegaciones de roles, 6 EFAULT de IPC, 1 denegación
FAT, 2 EFAULT de archivo y 2 rechazos de rango/tamaño. Solo lectura:
2 denegaciones FAT, 1 EFAULT y 1 rechazo de rango. Reloj tras cada sesión.

![Captura real de QEMU: editor y explorador mostrando la nota guardada](capturas/hito-17b-qemu.png)

PNG real de 1851 B (320×240), idéntico en Small y Debug a 32 MiB,
SHA-256 063285e070a70149630ef4a9749346c2dcb0b8cf9d9fc95d2fe8e86555c1cfde.

| Perfil | ELF (B) | PT_LOAD (B) | Libres 32/64 MiB antes y después | Durante |
|---|---:|---:|---|---|
| Small | 115.312 | 143.472 | 7893/16085 | 7789/15981 |
| Debug | 1.615.328 | 426.436 | 7823/16015 | 7719/15911 |

104 páginas dinámicas (416 KiB): 78 gráfica/entrada, 25 procesos
(7+6+6+6) y 1 disco. En 8 MiB Small, 1749 libres antes/después,
1645 durante (6580 KiB libres, 1612 KiB/1,574 MiB no libres,
incluido el prefijo DTB reservado de 1 MiB). Solo DMA de disco en
montaje rechazado: se recupera la página. Frente al perfil RAM de
esta revisión, +4096 B ELF y +5292 B PT_LOAD, una página DMA adicional.
Los ocho ELF previos conservan exactamente su tamaño ReleaseSmall;
PT_LOAD del escritorio -8 B y apps RAM -24 B, los demás idénticos.

### Regresión de rendimiento H17a

Mismo recuento 14→4 lecturas en montaje y 6→2 en lectura fragmentada.
En CI #79 Small medianas A/B 717,342→220,498 μs y 314,231→113,166
μs. No comparar tiempos absolutos entre runners: variación de host
compartido; no se ha medido latencia gráfica, IPC o escritura en H17b.

### Límites pendientes

La GUI sigue siendo de mosaico fijo, teclado ASCII y explorador de
hasta cuatro entradas (FAT admite ocho). La nota de 16 B debe existir;
el editor no crea archivos ni cambia metadatos. El perfil integrado
no incluye la shell de serie ni hereda toda la gestión de procesos de
propósito general. No hay IRQ de entrada/disco, journal, prueba de
corte de energía o hardware real. Se comprobó `persistent-image` por
CI, no el demo interactivo local. Próximo H18: IRQ de entrada y
benchmark de latencia, conservando el sondeo como referencia A/B.
