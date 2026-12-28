# H24 — Saneado y mapa de RAM rápidos

Estado: implementado, pendiente de CI y decisión de promoción.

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
El candidato inicial por defecto es u64 en ReleaseSmall; otros modos
conservan memset, pendiente de la comparación. Los dos backends usan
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
todas las regresiones H01–H23. La adopción depende de los resultados.

## Incidencias de verificación

[CI #145](https://github.com/Dekeitt/nano-os/actions/runs/52315979294):
50 Python, 86 Zig y 126/126 pasos en ambos modos. El factorial no llegó
a ejecutarse por un `done` ausente en el script Bash de CI; se corrigió
y se comprobó la sintaxis de todos los bloques Bash con `bash -n`.
No hay mediciones del factorial en #145, ni promoción de código.
