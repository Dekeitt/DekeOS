# H24 — Saneado y mapa de RAM rápidos

Estado: verificado y aceptado en [CI #147](https://github.com/Dekeitt/nano-os/actions/runs/52353379564).

H23 recuperó 255 páginas (1020 KiB), aunque limpiarlas con memset por
página costaba 7,375 ms de mediana en Small y 0,484 ms en Debug. Además,
`virtual.blockIsAvailable()` recorría 512 páginas para certificar cada
bloque físico de 2 MiB. H24 mide dos mejoras **independientes**.

## Saneado

`boot_scrub.clearPage` recibe exactamente una página de RAM alineada.
Backend de referencia: `@memset`. Alternativa Zig: 512 stores de u64
volátiles, obligando al compilador a mantener ancho de 64 bits, sin
agregar instrucciones asm, DC ZVA, suposiciones de línea de caché, SIMD
ni estado persistente. El llamante solo entrega páginas libres H23,
con las mismas reservas y guarda intactas. La función noinline permite
auditar la rutina real del ELF. Prueba nativa: patrón no cero en tres
páginas; solo la del centro cambia, todos sus bytes son cero. El probe
QEMU verifica el saneado antes del primer allocate.

`-Dboot-scrub-words=false` conserva memset; `true` fuerza u64.
El valor por defecto es u64 en ReleaseSmall; los demás modos
conservan memset. Debug se midió; ReleaseFast conserva el backend previo. Los dos backends usan
el mismo punto de llamada, distinto del inline H23; no confundir la
comparación controlada con comparar binarios de dos CIs diferentes.

## Comprobar bloques de la MMU con el bitmap reservado

Sea el tramo lógico de índices [first,first+count). El PMM ordena las
regiones por dirección física, elimina fracciones de página y rechaza
solapamientos. Así, la diferencia entre dos PA consecutivas es al menos
4096. Si la primera y última PA son exactamente base y
base+(count-1)*4096, todas las intermedias son contiguas. Esto acepta
regiones físicamente adyacentes y detecta agujeros, sin construir otra
tabla. Comprobar primero rango, alineación y desbordamiento.

Después leer solo las palabras relevantes del **bitmap de reservas**,
con máscara para los bits primero/último si son parciales; no consultar
used, pues las tablas MMU y otros marcos asignados necesitan identidad
RW/NX. Para un bloque de 2 MiB alineado en el bitmap, ocho palabras
u64 en vez de 512 comprobaciones de página (nueve si el índice lógico
no está alineado a 64). Se cuentan consultas solo con instrumentación.
No cambia la granularidad de hojas/bloques, W^X, ningún mapeo MMIO,
guarda, ABI ni dirección de carga. El PMM conserva tamaño y estructuras.

`-Dboot-map-bitmap=false` ejecuta la referencia por página.
Pruebas nativas: índice alineado/desplazado 8/9 palabras y 512 páginas,
asignada pero no reservada, reserva de un byte, margen de máscara,
regiones adyacentes/dispersas, final de bitmap, desbordamiento, y
evaluaciones diferenciales exhaustivas de longitudes límite + 4096
casos pseudoaleatorios reproducibles frente al recorrido por página.

## Factorial 2x2

| Variante | Saneado | Mapa |
|---|---|---|
| A | memset | página |
| B | stores u64 | página |
| C | stores u64 | bitmap |
| D | memset | bitmap |

A→B / D→C aísla saneado; A→D / B→C aísla mmap. La CI guarda dos rondas
en cada período 8/32/64 MiB Small y 32/64 MiB Debug, rotando orden.
Misma carga persistente: 9 capturas exactas por sesión, 7 lecturas, un
write, un FLUSH, disco entero esperado, misma cobertura y 104 páginas
dinámicas recuperadas. Comprobar ganancia H23, páginas estáticas,
tablas MMU, ELF y PT_LOAD. Medir ticks CNTPCT de saneado y construcción,
latencia host al primer frame y CPU host, sin atribuir rendimiento ni
energía a hardware físico.

```sh
for scrub in false true; do
  for bitmap in false true; do
    zig build persistent-image -Dboot-benchmark=true -Dboot-scrub-words=$scrub -Dboot-map-bitmap=$bitmap --prefix /tmp/nano-$scrub-$bitmap
  done
done
python3 tests/boot_start_performance.py --memset-page /tmp/nano-false-false/bin/nano-persistent.elf --word-page /tmp/nano-true-false/bin/nano-persistent.elf --word-bitmap /tmp/nano-true-true/bin/nano-persistent.elf --memset-bitmap /tmp/nano-false-true/bin/nano-persistent.elf --label ReleaseSmall --memory 8 32 64
```

La CI también usa binutils-aarch64-linux-gnu para desensamblar en el
host (no es dependencia del invitado ni del build habitual). Mantener
todas las regresiones H01–H23. La adopción se decide abajo.

## Incidencias de verificación

[CI #145](https://github.com/Dekeitt/nano-os/actions/runs/52315979294):
50 Python, 86 Zig y 126/126 pasos en ambos modos. El factorial no llegó
a ejecutarse por un `done` ausente en el script Bash de CI; se corrigió
y se comprobó la sintaxis de todos los bloques Bash con `bash -n`.
No hay mediciones del factorial en #145, ni promoción de código.

## Resultados verificados: CI #147

Zig 0.15.2, QEMU 8.2.2 TCG. Job 161926499965, código medido
`a90af94b676481322f8e8232d6a7d8bf827cdaa2`. Se guardan las 40 muestras
factoriales y las 20 muestras de regresión H23, incluidos ticks, frecuencia,
RAM, huella y tiempos host, en [JSON](benchmarks/h24-boot-speed.json).

Medianas por modo sobre seis muestras por variante Small (2 por RAM) y
cuatro Debug (2 por RAM), en ms. La columna conjunta es la mediana de la
suma por muestra, no la suma de las dos medianas.

| Modo | Variante | Saneado | Mapa | Conjunto | Primer frame host |
|---|---|---:|---:|---:|---:|
| Small | A memset/página | 4,856 | 1,701 | 6,620 | 146,800 |
| Small | B u64/página | 0,599 | 1,734 | 2,345 | 142,425 |
| Small | C u64/bitmap | 0,602 | 1,023 | 1,631 | 141,490 |
| Small | D memset/bitmap | 4,894 | 1,028 | 5,921 | 146,691 |
| Debug | A memset/página | 0,501 | 6,160 | 6,853 | 159,900 |
| Debug | B u64/página | 1,487 | 6,216 | 7,787 | 162,766 |
| Debug | C u64/bitmap | 1,491 | 2,818 | 4,304 | 158,080 |
| Debug | D memset/bitmap | 0,509 | 2,849 | 3,369 | 156,992 |

Se adopta C en Small: saneado -87,6 %, mapa -39,9 %, conjunto
-75,4 %, primer frame host -3,6 % (5,310 ms). En Debug se adopta D:
mapa -53,7 %, conjunto -50,8 %, primer frame -1,8 %. u64 empeora
saneado Debug (~3x) frente a memset en ambos pares. ReleaseFast mantiene
memset por no tener factorial específico. Bitmap por defecto en todos
los modos. No extrapolar a latencia de hardware físico, energía ni
repetibilidad estadística con pocas muestras.

| RAM | Bloques 2 MiB | Consultas por página | Consultas bitmap |
|---|---:|---:|---:|
| 8 MiB | 3 | 1536 | 24 |
| 32 MiB | 15 | 7680 | 120 |
| 64 MiB | 31 | 15872 | 248 |

64x menos consultas, no 64x más velocidad de arranque. Las 40 sesiones
conservaron 360 capturas exactas, FAT16 completo esperado, 7 lecturas,
1 write y 1 FLUSH por sesión. Todas restituyen 104 páginas dinámicas,
7 páginas de tablas y raíz 0x40001000. Las pruebas comparan también las
hojas y bloques y la contabilidad exacta. CI verde: 50 Python, 86 Zig,
126/126 pasos en Small y Debug, todas las regresiones H01–H23,
incluidas latencias de entrada, daño gráfico, reposo, Block y GPU IRQ,
deadline físico, huella de 8 MiB y A/B recuperación de RAM.

### Huella y precisión de las cifras

| Perfil normal | ELF H23 → H24 (B) | PT_LOAD H23 → H24 (B) |
|---|---:|---:|
| Mínimo Small | 25120 → 25120 | 41376 → 41496 |
| Persistente Small | 127600 → 127600 | 151868 → 151968 |
| Persistente Debug | 1673888 → 1675408 | 456092 → 457212 |

Persistente normal: mismas 39/112 páginas estáticas Small/Debug que H23;
32/64 MiB dejan 8145/16337 páginas restauradas en Small y 8072/16264
en Debug. En 8 MiB Small se mantienen 2001 restauradas y 1897 activas
(libres durante sesión). No aumenta la huella paginada normal.

En Debug **instrumentado**, bitmap añade una página estática (112→113),
por el tamaño de código de la instrumentación y la alineación del ELF.
En el A/B H23 reejecutado se recuperan 255 páginas brutas en todas las
configuraciones; netas 255 (1020 KiB) en los seis pares Small y 254
(1016 KiB) en los cuatro pares Debug instrumentado. No confundir con el
perfil normal, donde no aparece esa página adicional. Los tiempos
factoriales pertenecen únicamente a los binarios instrumentados.

### Auditoría de código máquina y limitaciones

El log de Debug muestra `memset` vectorizado: `stp q0, q0`, `str d0`
y un resto `strb`; el bucle u64 usa `str x8, [x9, x10, lsl #3]`.
ReleaseSmall está despojado de símbolos, por lo que la extracción por
nombre de la CI no devolvió instrucciones: no se afirma haber confirmado
el backend exacto de memset en Small por desensamblado. Sí se verificó
el comportamiento, el ancho de stores exigido por Zig en el código
fuente y el efecto medido. Para una auditoría futura, usar ELF con
símbolos sin modificar el backend optimizado.

Siguiente: [H25](https://github.com/Dekeitt/nano-os/issues/25), mejorar
`allocateRun` y `freeRun` por palabra sin cambiar first-fit, región,
error ni atomicidad transaccional.
