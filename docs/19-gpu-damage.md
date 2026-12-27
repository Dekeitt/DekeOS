# Hito 19 — Daño gráfico preciso y rendimiento GPU

Estado: implementación en rama, pendiente de CI. QEMU virt-8.2, AArch64,
Zig 0.15.2, sin nueva ABI ni DMA EL0. Solo escritorio FAT16 integrado.

## Diseño

El compositor anteriormente invalidaba todo el panel al editar un solo
carácter, y ambos paneles enteros al cambiar el foco; un salto del cursor
unía los dos extremos en el mayor rectángulo. B (por defecto) marca
celdas de glifos visibles que difieren (5×7 por carácter aislado), solo las
cabeceras que cambian de foco, y elimina repintado cuando el cursor no
cambia por saturación al borde. Se salta el recorrido de glifos fuera del
clip. Los fallos de clientes conservan el repintado de panel completo.

`Damage` acumula como máximo dos rectángulos disjuntos; fusiona solapes
siempre y regiones próximas cuando el área extra ≤256 píxeles (1 KiB,
heurística, no latencia calibrada). Al saturar, selecciona el par de menor
área adicional, y vuelve a comprobar coalescencia. EL0 pinta la escena
recortada por cada región, no introduce estado de píxeles duplicado. EL1
rederiva su daño a partir de lotes validados; verifica el bounding box
contra raster.Surface.dirty. B transfiere cada región (1 o 2) antes de un
solo RESOURCE_FLUSH del bounding box. Así un movimiento lejano puede
usar tres comandos frente a dos, pero reduce bytes transferidos; no se
promete atomicidad del scanout físico ni menos píxeles de flush que la
unión. A usa la unión histórica y repintado de panel completo.

Misma ABI de comandos/draw/present, una cola GPU, un framebuffer, sin
heap ni nuevas páginas dinámicas. `APPS: frame rect` representa bounds;
`bytes` representa suma de transferencias, no área de flush.

## Verificación y repetición

```
zig build persistent-image -Dgpu-optimized=false -Dgpu-benchmark=true -Dinput-benchmark=true --prefix /tmp/nano-gpu-a
zig build persistent-image -Dgpu-optimized=true -Dgpu-benchmark=true -Dinput-benchmark=true --prefix /tmp/nano-gpu-b
python3 tests/gpu_performance.py --union /tmp/nano-gpu-a/bin/nano-persistent.elf --precise /tmp/nano-gpu-b/bin/nano-persistent.elf
```

A/B con IRQ de entrada en ambos, modos Small 8/32/64 MiB y Debug 32/64 MiB;
orden alternado, disco desechable RO, oráculo independiente de píxeles.
Cargas: 16 ediciones de un glifo, 9 cambios de foco, 8 movimientos próximos,
6 saltos largos, borde y saturación, ráfaga de tres TAB, inicialización.
Registrar región, comandos confirmados, bytes, área flush, lotes SVC,
píxeles escritos por raster (incluye overdraw), contador invitado en torno
al raster/daño, transferencia y flush por separado, así como tiempo host
QMP→marcador frame y QMP→píxeles confirmados. Instrumentación altera
latencias y no incluye emisión de comandos EL0 en raster_ticks. No
imponer umbrales de tiempo. Verificar bytes y cobertura rectangular,
comparación pixel a pixel, secuencia de frames, ausencia de frame en B al
saturar cursor, 104 páginas dinámicas y disco completo idéntico. CI H18
mantiene A de GPU en ambas opciones de entrada; smoke usa B por defecto.

No se introduce cursor hardware, doble buffer, GPU 3D, IRQ GPU, datos
físicos ni creación de archivos. Preparar muestras originales y resumir
medidas solo después de CI verde.
