# Hito 18 — Entrada IRQ y latencia

Estado: verificado en CI #84. QEMU virt-8.2, GICv2,
Cortex-A53, 1 CPU, Zig 0.15.2; no se cambia hardware ni ABI.

## Diseño

Solo el perfil FAT16 persistente cambia por defecto. Los perfiles previos
siguen usando su sondeo. `-Dinput-irq=false` selecciona la referencia
persistente A (mismo compositor, corrección de drenado de SYN y reloj).
`-Dinput-benchmark=true` instrumenta A y B (apagado por defecto).

Antes de MMU se copian rutas de transportes virtio del DTB validado; solo
SPI del rango conocido, tamaño 0x200, GIC padre con 3 celdas, flanco
ascendente o nivel alto (se respeta ICFGR). La pantalla, el bloque y UART
no obtienen IRQ nuevas. El GIC habilita únicamente teclado y ratón; el
controlador ACK de MMIO precede EOI del token original. IRQ de EL0 vuelve
al mismo contexto, IRQ de EL1 retorna al mismo frame. Nada de I/O VFS,
GPU, IPC, asignación o UART en esa ruta. Las colas se drenan en EL1 con
IRQ enmascaradas; tras comprobar que ambas están vacías, WFI con DAIF.I=1
impide la carrera despertar→dormir. Se habilitan brevemente IRQ para
atender pendientes y se vuelve a enmascarar. Solo una nueva IRQ de input
hace volver al sondeo B; los ticks de 10 Hz siguen ejecutándose. Al salir,
deshabilitar SPI/ACK antes de reset y reciclaje de DMA.

## Prueba reproducible

```
zig build persistent-image -Dinput-irq=false -Dinput-benchmark=true --prefix /tmp/nano-input-poll
zig build persistent-image -Dinput-irq=true -Dinput-benchmark=true --prefix /tmp/nano-input-irq
python3 tests/input_latency.py --poll /tmp/nano-input-poll/bin/nano-persistent.elf --irq /tmp/nano-input-irq/bin/nano-persistent.elf
```

La prueba no toca discos reales, monta imagen temporal RO, compara el
archivo íntegro al salir. 16 estímulos por dispositivo y modo, espera
pseudoaleatoria fija para variar fase de temporizador, orden A/B alternado
por RAM. Validar secuencia/tecla/SYN, repintado, píxeles de oráculo,
ráfaga de tres TAB (down/up), recuperación de memoria y continuidad del
reloj. 8/32/64 MiB Small, 32/64 MiB Debug. No imponer umbrales de tiempo
al runner compartido. Mediana, p95 nearest-rank y máximo; muestras crudas
JSON. Tres observaciones host desde envío QMP (incluyen IPC, planificación
host, TCG, salida serie, retorno QMP y captura); medida invitado separada
por contador CNTPCT desde entrega de evento hasta fin de GPU.present.
IRQ→dequeue es proxy del último IRQ del puerto con generación nueva, no
marca de llegada física ni asociación exacta de cada evento. No comparar
relojes host e invitado ni interpretar p95 de 16 muestras como garantía RT.

No se mide consumo eléctrico ni FPS sostenido; no hay IRQ de disco, SMP,
placa física, ABI nueva ni scheduler general.

CI #82: 75/75 Zig, fallo de guardado de escritorio y almacenamiento
independiente en 32 MiB; 64 MiB persistente correcto. El límite de 20 M
iteraciones de Block.request pasaba a ser un plazo variable según TCG.
Se sustituye por plazo del contador físico de 3 s (consulta cada 256
iteraciones), diagnóstico del error y mismo fail-stop sin reciclar DMA.
Es una hipótesis de robustez, no se ha identificado la causa exacta de
CI #82 porque no registraba el error de transporte.

## Resultados verificados

[CI #84](https://github.com/Dekeitt/nano-os/actions/runs/52172542078), commit `c0abbde7fdcec4cad49170303f715824d76a39f3`: success, 39/39 Python, 75/75 Zig y 120/120 pasos en Small y Debug. 68 arranques de regresión (20 persistentes), 42 benchmark H17a y 10 sesiones de entrada A/B. 110 capturas exactas de persistencia, 320 estímulos medidos y 30 TAB de ráfaga (60 transiciones). 360 frames del benchmark, 340 comparaciones exactas de píxeles (escena inicial, 32 estímulos y estado final de ráfaga en cada sesión). Sin cambios del disco RO. Muestras originales en [JSON](benchmarks/h18-input-latency.json).

Medianas en milisegundos desde envío QMP hasta observar el marcador serie APPS frame o pixels confirmados; cada par es A sondeo → B IRQ. Instrumentación incluida en ambos.

| Modo | MiB | Teclado, frame ms | Ratón, frame ms | Teclado, píxeles ms | Ratón, píxeles ms | Consultas de cola |
|---|---:|---:|---:|---:|---:|---:|
| ReleaseSmall | 8 | 73,894 → 3,233 | 41,520 → 2,899 | 75,724 → 5,060 | 43,297 → 4,587 | 305 → 243 |
| ReleaseSmall | 32 | 64,435 → 3,254 | 46,423 → 2,999 | 66,588 → 5,064 | 48,198 → 4,761 | 307 → 243 |
| ReleaseSmall | 64 | 66,007 → 3,294 | 60,851 → 2,845 | 67,849 → 5,116 | 62,659 → 4,572 | 305 → 243 |
| Debug | 32 | 69,255 → 5,473 | 47,749 → 3,199 | 71,112 → 7,347 | 49,544 → 4,923 | 309 → 243 |
| Debug | 64 | 70,136 → 5,432 | 56,950 → 3,170 | 72,132 → 7,284 | 58,795 → 4,933 | 305 → 243 |

En 32 MiB Small, QMP→marcador entrega teclado 62,951→1,858 ms, ratón 46,053→2,471 ms. QMP→frame p95 teclado 101,214→3,671 ms, ratón 87,285→3,779 ms (n=16 por dispositivo/p95 coincide con máximo). QMP→píxeles medianas 66,588→5,064 y 48,198→4,761 ms, respectivamente. Reloj invitado entrega→GPU present teclado 1,645→1,542 ms, ratón 0,652→0,645 ms. Proxy último IRQ→entrega en B 0,046 y 0,846 ms. No confundir estos relojes ni asumir latencia aplicación medida directamente por EL0. La mejora grande consiste en quitar la espera al siguiente tick, no en acelerar GPU.

Cada sesión B: 18 IRQ teclado + 16 ratón, 0 vacías, 87 eventos entregados (mismo recuento en A), 243 consultas. Total 1531→1215 consultas (-20,64%); 219 despertares de solo reloj sin consulta de entrada. No es una medición de energía ni comparación entre diferentes emuladores.

| Perfil normal | ELF B | PT_LOAD B | Libres al salir (32/64 MiB) |
|---|---:|---:|---|
| Persistente Small IRQ | 119.408 | 147.648 | 7892/16084 |
| Persistente Debug IRQ | 1.634.560 | 439.948 | 7821/16013 |
| Kernel mínimo Small | 25.120 | 40.860 | — |

104 páginas dinámicas recuperadas como H17b. En 8 MiB Small quedan 1748 libres antes/después, 1644 durante (6576 KiB libres, 6,42 MiB; 1 MiB DTB reservado). Una página estática adicional frente a H17b. Benchmark instrumentado Small A 115.312/144.652 B y B 119.408/147.672 B; Debug A 1.625.368/430.236 B y B 1.639.752/440.684 B. No comparar estos valores instrumentados con Debug normal.

H17a: recuentos intactos 14→4 y 6→2; medianas montaje 3336,251→829,863 μs, lectura 1519,338→421,346 μs en CI #84. Variabilidad considerable de host frente a CI #83: no usar valores absolutos entre runners.

CI #83 verificó regresiones completas, pero el script A/B no aceptaba CRLF del marcador de sondeo. Se corrigió sin cambiar el kernel en CI #84. Sin hardware físico ni nueva ABI. Siguiente propuesta: medir y optimizar transferencias/repaint GPU con los contadores obtenidos, sin aumentar la memoria dinámica ni introducir nuevas dependencias.
