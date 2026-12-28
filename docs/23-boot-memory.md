# H23 — Recuperar memoria de arranque

Estado: implementado en rama H23, pendiente de verificar con Zig 0.15.2 y QEMU.

## Motivación

El arranque directo ELF de QEMU virt-8.2 coloca el DTB en 0x40000000;
el kernel empieza en 0x40100000. H03-H22 reservaban todo ese MiB, aunque
después del parseo no se consulta el árbol. Recuperar el hueco sin mover
el kernel libera hasta 255 marcos de 4096 B (1020 KiB), no una cifra
de ahorro neto hasta comprobar tamaños de secciones y tablas.

```text
0x40000000         0x40001000                       0x40100000
| guarda 4 KiB     | RAM libre si no reservada       | kernel ...
| sin traducción   | identidad EL1 RW/NX             | RX/R/RW-NX
```

No reservar menos por el tamaño aparente del DTB: la decisión depende
de la vida útil y contrato de plataforma. El mapa y las rutas VirtIO
contienen enteros, no punteros al árbol. El lector rechaza reserva
dinámica no representable e initrd; no hay firmware residente, UEFI,
SMP ni otros consumidores en la configuración soportada.

## Implementación

- `Allocator.initBoot` valida límites, cobertura RAM, conflicto kernel
  y reservas, reutilizando sus bitmaps actuales. Se distingue guarda y
  kernel de las reservas reales `memreserve` y `/reserved-memory`.
  No se añade operación de desreservar memoria durante ejecución.
- Cualquier byte reservado veta la página entera. No se consumen slots
  adicionales del mapa firmware para reservas internas. La primera
  página permanece reservada incluso si no hay entradas del DTB.
- Después de validar todas las rutas, RAM, reservas y MMIO, se sanea
  cada marco libre del prefijo antes de retornar de physical.init().
  IRQ enmascaradas, un núcleo, ningún consumidor del PMM hasta entonces.
- MMU usa las mismas tablas: las hojas recuperadas son identidad EL1
  RW/NX, incluidas las páginas de tablas y DMA. No se toca el ELF,
  el ABI, los permisos del kernel ni la aplicación.
- `-Dreclaim-boot=false` conserva la reserva completa para A/B.
  `-Dboot-benchmark=true` instrumenta solo el saneado y construcción
  de tablas con CNTPCT, sin reloj periódico ni telemetría continua.

## Pruebas y condiciones de promoción

Pruebas nativas: reservas parciales, adyacentes, saturación del mapa
y rechazo de initrd/conflicto/desbordamiento. Probes QEMU comprueban
saneado antes del primer allocate, agotamiento, reuso, protección
de páginas reclamadas (descriptor y AT EL1/EL0), guarda, W^X y retiro.
Los oráculos del host siguen exigiendo cobertura y cuentas exactas
para QEMU directo sin reservas reales; los marcos privados pueden estar
debajo del kernel, pero nunca en guarda, kernel o fuera de RAM.

A/B: dos rondas por 8/32/64 MiB Small y 32/64 MiB Debug, orden alternado,
misma sesión FAT16 de escritura con píxeles exactos, salida, imagen
completa idéntica y 104 páginas dinámicas recuperadas. Medir ganancia
neta tras MMU, tamaño ELF/PT_LOAD, ticks saneado y tablas, tiempo host
hasta primer frame y CPU QEMU. No equivalen a tiempo en placa física.

```sh
for reclaim in false true; do
  zig build persistent-image -Dreclaim-boot=$reclaim -Dboot-benchmark=true --prefix /tmp/nano-boot-$reclaim
done
python3 tests/boot_memory_performance.py --keep /tmp/nano-boot-false/bin/nano-persistent.elf --reclaim /tmp/nano-boot-true/bin/nano-persistent.elf --label ReleaseSmall --memory 8 32 64
```

La decisión depende de las pruebas, no del tamaño esperado. La memoria
que el firmware declara reservada no se reclama: [DTSpec 5.3](https://devicetree-specification.readthedocs.io/en/latest/chapter5-flattened-format.html#memory-reservation-block).
