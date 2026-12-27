# Hito 19 — Daño gráfico preciso y rendimiento GPU

Estado: verificado en CI #87 (27-12-2026). QEMU virt-8.2, AArch64,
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
físicos ni creación de archivos.


## Resultados verificados

[CI #87](https://github.com/Dekeitt/nano-os/actions/runs/52175268197),
commit `8262c40415cfcc351528a1966c0b88005b4cac4b`: success.
40/40 Python, 78/78 Zig y 122/122 pasos por modo, 68 smoke (20
persistentes), 42 benchmark H17a, 10 sesiones H18 y 10 sesiones H19.
H19: 455 frames (46 A y 45 B por cada par), 440 capturas comparadas
píxel a píxel, incluido el estado final de ráfaga y cursor saturado.
Sin cambios del disco RO. QEMU 8.2.2, TCG, mismo runner.
[Muestras originales y resúmenes (JSON)](benchmarks/h19-gpu-performance.json).

Medianas por operación, 32 MiB ReleaseSmall. A → B. Los contadores
deterministas de bytes y píxeles escritos coinciden en los cinco pares,
incluido Debug.

| Carga | Bytes transferidos | Píxeles escritos (con overdraw) | Comandos GPU | Raster ms | Host QMP→frame ms | Host QMP→píxeles ms |
|---|---:|---:|---:|---:|---:|---:|
| Inicial (1) | 307200 → 307200 | 213961 → 213961 | 2 → 2 | 0,395 → 0,545 | — | — |
| Edición (16) | 72000 → 140 | 58335 → 114 | 2 → 2 | 0,085 → 0,009 | 2,772 → 2,168 | 4,665 → 3,841 |
| Foco (9) | 243200 → 36608 | 189727 → 37120 | 2 → 3 | 0,240 → 0,067 | 2,514 → 2,227 | 4,121 → 3,803 |
| Ratón cerca (8) | 400 → 400 | 194 → 194 | 2 → 2 | 0,005 → 0,010 | 2,373 → 2,172 | 3,974 → 3,717 |
| Ratón lejos (6) | 185760 → 640 | 141186 → 402 | 2 → 3 | 0,190 → 0,014 | 2,758 → 2,171 | 4,341 → 3,746 |
| Borde (2) | 270496 → 324 | 196571,5 → 135,5 | 2 → 3 | 0,259 → 0,013 | 2,810 → 2,302 | 4,411 → 3,889 |
| Saturado (1 A / 0 B) | 4 → 0 | 2 → 0 | 2 → 0 | 0,002 → — | — | — |
| Ráfaga (3) | 243200 → 36608 | 189727 → 37120 | 2 → 3 | 0,238 → 0,066 | — | — |

Totales por sesión (misma secuencia de entradas y estado final):
5.549.956→738.824 B (-86,69 %), 4.292.766→646.420 píxeles escritos
(-84,94 %), 20.100→2.300 operaciones de dibujo (-88,56 %) y
1269→179 lotes; 92→106 comandos GPU. Todos los saltos largos B (6 por
sesión) usan dos transferencias; el área mediana de flush sigue siendo
46.440 píxeles. La edición reduce transferencia 514,29×, no implica
esa aceleración en tiempo. Transferencia invitada mediana en 32 MiB
Small, edición 0,073→0,053 ms, lejos 0,071→0,066 ms; flush
0,028→0,027 y 0,027→0,026 ms. Variabilidad y colas TCG: algunos p95
empeoran, especialmente transferencias separadas. La rasterización
inicial y de ratón próximo añade coste. El umbral 256 px es heurístico
y no se afirma óptimo para otra GPU. No extrapolar a consumo, FPS,
latencia de pantalla física ni otros SO. El reloj host y el contador
invitado miden tramos diferentes.

| Perfil normal | ELF B H18→H19 | PT_LOAD B H18→H19 | Páginas libres restauradas 32/64 MiB |
|---|---:|---:|---|
| Persistente Small IRQ | 119408 → 119408 | 147648 → 148672 | 7892 / 16084 |
| Persistente Debug IRQ | 1634560 → 1646008 | 439948 → 444508 | 7820 / 16012 |
| Kernel mínimo Small | 25120 → 25120 | 40860 → 40860 | — |

104 páginas dinámicas (416 KiB) recuperadas en todos los pares,
78 gráficos/entrada + 25 privadas + 1 bloque. En normal Small de
8 MiB se restauran 1748 páginas (1644 durante la sesión, antes de
liberar gráficos y disco). Respecto H18, el número de páginas libres
normal Small queda intacto y Debug reserva una página estática más.
En el benchmark instrumentado, Small restaura 1747/7891/16083
páginas en ambas variantes; Debug A 7820/16012 y B 7819/16011. No se afirma que 8 MiB sean el
mínimo absoluto. Perfil A/B instrumentado Small ELF 123504 B ambos,
PT_LOAD 148580→149424; Debug ELF 1642760→1652664 B y PT_LOAD
442876→446668 B. No comparar Debug instrumentado con binario normal.

La regresión de persistencia conserva 110 capturas exactas,
7 lecturas/1 escritura/1 FLUSH en guardado, 5 lecturas en reinicio/RO,
4 en FAT corrupta; disco íntegro esperado y fallos de clientes aislados.
Regresiones de H17a/H18 y reloj pasan. El perfil mínimo no crece; algunos
perfiles gráficos históricos sí aumentan ligeramente PT_LOAD por el
código común, aunque mantienen el comportamiento histórico.

Siguiente propuesta H20: reposo sin tick periódico en el escritorio
persistente cuando no hay trabajo, con plazo explícito y comprobación
de continuidad del reloj, recepción IRQ sin pérdidas y comparación
A/B de despertares. Conservar scheduler periódico de otros perfiles.
