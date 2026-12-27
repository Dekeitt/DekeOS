# Hito 16 — VirtIO Block y persistencia FAT16

Perfil separado `nano-storage.elf` para QEMU virt-8.2, AArch64/Zig 0.15.2.
No usa Linux en el invitado. La shell ELF de usuario utiliza la ABI VFS
existente; el kernel traduce operaciones de archivo a sectores FAT16.

```text
Shell EL0: ls, cat, put, exit
     | SVC 3..6 / write / exit
     v
EL1: copia verificada de buffers, descriptores y offsets
     | adaptador FAT VFS
     v
FAT16: BPB, dos FAT, raíz 8.3, cadenas validadas
     | readSector / writeSector / flush
     v
VirtIO Block MMIO moderno: 1 cola split, 1 página DMA
     | QEMU
     v
Archivo .img desechable del host (no dispositivo físico)
```

## Ejecutar

```sh
zig build storage
zig build storage-image
zig build test --summary all
zig build test -Doptimize=Debug --summary all
```

`storage` genera una imagen temporal de 4 MiB, que elimina al cerrar QEMU
(Ctrl-C). Dentro: `ls`, `cat /welcome.txt`,
`put /note.txt NANOOS PERSISTS!`, `cat /note.txt`, `exit` (regresa al
kernel idle). `probe` verifica la ABI en la **imagen de demostración**
específica. El generador `python3 tests/make_fat16.py NUEVO.img` solo crea
un archivo nuevo (no sobrescribe). Para conservarlo entre arranques,
usar **exclusivamente esa nueva imagen de prueba**:

```sh
zig build storage-image
python3 tests/make_fat16.py demo.img
qemu-system-aarch64 -machine virt-8.2,virtualization=off,secure=off,gic-version=2 \
  -cpu cortex-a53 -smp 1 -m 32M -nic none -display none -monitor none -serial stdio \
  -global virtio-mmio.force-legacy=false \
  -drive if=none,id=storage,format=raw,cache=writeback,file=demo.img \
  -device virtio-blk-device,drive=storage -kernel zig-out/bin/nano-storage.elf
```

No usar archivos de información real, rutas de dispositivos ni medios físicos.

## Contrato de esta revisión

- VirtIO moderna versión 1 (protocolo VirtIO 1.2), dispositivo Block ID 2,
  capacidad en sectores de 512 B, una petición en vuelo. Negociación de
  RO y FLUSH (obligatorio en modo escritura); barreras, validación de
  índice/longitud/estado de respuesta, timeout acotado y reset confirmado
  antes de scrub y liberación DMA. Sin IOMMU/PCI/multiqueue/IRQ de disco.
- FAT16 superfloppy (sin particiones), sector y clúster de 512 B, una
  reserva, dos FAT, raíz de 16..64 slots, 8 archivos regulares como
  máximo y tamaño <=4 KiB, nombres ASCII 8.3, atributos RO/archivo.
  Se comprueba recuento FAT16 por geometría y capacidad, entradas
  reservadas, ambas copias para las cadenas de los archivos, terminación
  exacta y ausencia de ciclos, solapamiento de clústeres y duplicados.
  Subdirectorios y LFN se rechazan. No es un comprobador FAT completo:
  no revisa clústeres libres ni todas las entradas no utilizadas.
- Lectura de archivos fragmentados, peek/commit del offset tras copiar
  a EL0. Escritura **solo en archivos existentes, no RO, de un clúster,
  dentro de su tamaño asignado**. No crear, truncar, ampliar ni modificar
  las FAT o el directorio. Read-modify-write de un sector, luego FLUSH.
  No hay garantía transaccional si se interrumpe una escritura ni
  compatibilidad frente a montajes concurrentes.
- SVC válidas retornan al coordinador EL1 antes de ejecutar I/O de disco;
  el usuario no puede mapear DMA/MMIO ni elegir LBA. UART en espera WFI
  por tick; sondeo síncrono del dispositivo con IRQ enmascaradas; no se
  mide latencia. Un único dueño de FAT/drive y contexto EL0, sin
  integración todavía con el escritorio del hito 15.

## Pruebas

Imagen reproducible 8192 sectores: WELCOME.TXT fragmentado (700 B, dos
clústeres no contiguos), NOTE.TXT (16 B, espacio fuera del archivo con
sentinela), RO.TXT y EMPTY.TXT. CI prueba 32/64 MiB ReleaseSmall/Debug:
guardar, FLUSH, terminar QEMU, verificar todos los bytes del archivo
host (solo cambia el área de NOTE.TXT), nuevo arranque del mismo disco,
intento de escribir en drive RO, y montaje rechazado de FAT incoherente.
Validación de rangos, permisos, punteros y reaper; tras cada boot DMA
recuperado y reloj activo. Parser y VFS también en pruebas nativas.
34 Python pasan local; Zig/QEMU pendientes en CI (no instalados aquí).

Referencias de diseño: [VirtIO 1.2, OASIS](https://docs.oasis-open.org/virtio/virtio/v1.2/virtio-v1.2.html)
y [Microsoft FAT specification 1.03](https://www.scs.stanford.edu/~zyedidia/docs/_other/fat.pdf).
