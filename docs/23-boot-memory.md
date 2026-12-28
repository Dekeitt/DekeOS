# H23 — Recuperar memoria de arranque

Estado: **verificado** por [CI #138](https://github.com/Dekeitt/nano-os/actions/runs/52309748318), código `0a866031`, Zig 0.15.2 y QEMU TCG 8.2.2, x86_64.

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

## Pruebas y criterio de promoción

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

## Resultados CI #138

47/47 Python, 83/83 Zig y 124/124 pasos por modo, regresiones H01–H22
verdes. Los cuatro probes 32/64 MiB Small/Debug verificaron todo el
saneado antes de asignar y los permisos/apertura de cada página. A/B H23:
20 sesiones (10 pares, 2 rondas por configuración), 180 capturas
exactas y 20 imágenes finales idénticas a la esperada. 7 lecturas, una
escritura y un FLUSH por sesión. Después del cierre, se recuperaron todas
las 104 páginas dinámicas. Sin firmware extra ni reservas reales en
QEMU; los casos con reservas parciales/adyacentes, mapa lleno e initrd
son pruebas sintéticas Zig, no arranques de placa física.

| Modo / RAM | PMM libre A → B | MMU y salida A → B | Durante sesión A → B | Ganancia neta |
|---|---:|---:|---:|---:|
| Small 8 MiB | 1753 → 2008 | 1746 → 2001 | 1642 → 1897 | 255 p. |
| Small 32 MiB | 7897 → 8152 | 7890 → 8145 | 7786 → 8041 | 255 p. |
| Small 64 MiB | 16089 → 16344 | 16082 → 16337 | 15978 → 16233 | 255 p. |
| Debug 32 MiB | 7824 → 8079 | 7817 → 8072 | 7713 → 7968 | 255 p. |
| Debug 64 MiB | 16016 → 16271 | 16009 → 16264 | 15905 → 16160 | 255 p. |

A/B instrumentados y perfiles normales H23 coinciden en marcos libres
finales. El escritorio usa **7 páginas de tablas MMU en ambos casos**,
39 páginas estáticas Small y 112 Debug; raíz B en 0x40001000 (primera
página recuperada). La ganancia bruta y neta es exactamente 1020 KiB
en todas las configuraciones. Con 8 MiB, el presupuesto no libre en
sesión (kernel alineado, guarda, tablas, dinámica) pasa de 406 páginas
(1624 KiB) a 151 (604 KiB), -62,81 %. No es un mínimo de RAM probado,
ni consumo del proceso QEMU en el host.

| Perfil normal | ELF H22 → H23 (B) | PT_LOAD H22 → H23 (B) |
|---|---:|---:|
| Mínimo Small | 25120 → 25120 | 40860 → 41376 |
| Persistente Small | 127600 → 127600 | 151320 → 151868 |
| Persistente Debug | 1671920 → 1673888 | 454620 → 456092 |

No crecen las páginas estáticas del mínimo (11) ni del persistente
(39/112) frente a H22. El mínimo arranca en 8 MiB con 2030 páginas libres
tras 6 tablas; normal 32 MiB con 8174 libres, vs 7919 antes de H23.

### Latencia y coste

Medianas por modo agregando las mismas configuraciones (6 muestras por
variante Small, 4 Debug); milisegundos. La latencia host incluye crear el
proceso, inicializar QEMU, boot, montaje y la primera presentación
detectada por serie; no es tiempo de arranque en placa física.

| Métrica | Small A → B | Debug A → B |
|---|---:|---:|
| Saneado invitado | 0,008 → 7,375 | 0,015 → 0,484 |
| Construcción tablas invitado | 1,985 → 2,027 | 7,420 → 7,737 |
| Host → primer frame | 144,612 → 151,866 | 163,556 → 165,783 |
| Sesión total host | 745,748 → 748,814 | 761,736 → 762,155 |
| CPU QEMU total (suma por modo) | 1250 → 1270 | 890 → 910 |

Small: saneado B 7,330–7,413 ms; aumento de primer frame de 6,179–
8,161 ms en los seis pares. Debug: saneado B 0,468–0,485 ms. Hay ruido,
p. ej. un par Debug 64 MiB aumenta 2,723 ms el mapeo. No inferir energía,
rendimiento en placa, FPS o mejora de tiempo de boot; la ganancia
comprobada es RAM. El coste de Small se paga una vez, no por frame.
Se acepta B por defecto: +1020 KiB a cambio de ~7,4 ms de saneado Small,
sin páginas estáticas/dinámicas adicionales y con todas las pruebas verdes.

[Datos brutos de 20 sesiones, huellas, cuentas, ticks y tiempos](benchmarks/h23-boot-memory.json).
[H24](https://github.com/Dekeitt/nano-os/issues/24): auditar la diferencia
de saneado Small/Debug y probar limpieza por palabras alineadas, medir
por separado una consulta de rango de reservas por bitmap (512 páginas
por bloque → hasta 8 palabras alineadas). No reducir seguridad para
acelerar, ni introducir estado nuevo.
