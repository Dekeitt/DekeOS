# Hito 18 — Entrada IRQ y latencia

Estado: implementación en rama, pendiente de CI. QEMU virt-8.2, GICv2,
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
