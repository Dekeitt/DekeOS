# Medición 31 — ¿Compensa leer el disco por bloques?

Medición previa a un posible cambio. **Decisión: no implementarlo con los límites
actuales.** El kernel no se ha modificado.

> Al ampliarse el límite, la lectura agrupada se implementó en el
> [hito 31](33-large-files.md).

## Qué hace hoy el sistema

- Archivos de hasta 4 KiB (8 clústeres) y 8 archivos por volumen.
- La FAT ya tiene caché desde H17: una ventana de un sector por espejo.
- Un sector por petición y uno de datos en caché.

En las trazas del escritorio (H21, 8/32/64 MiB) una sesión hace de 5 a 7 lecturas:
los sectores 0, 1, 33 y 65 al montar, y el 74, la nota. Ningún programa lee dos
sectores de datos seguidos. Solo 0 y 1 son contiguos: se ahorraría **una**
petición, de 0,1 a 0,5 ms, en un primer fotograma de 64–74 ms.

## Prototipo

En una copia aparte, no integrada: una petición lee hasta 7 sectores contiguos,
los que caben en la página DMA existente, sin más RAM. El límite de archivo se
amplió a 64 KiB solo para medir. ReleaseSmall, 32 MiB, QEMU TCG, mediana de 9
muestras; lecturas de 256 B, como permite la ABI.

| Archivo | Peticiones, 1 → 7 sectores | Tiempo | Instrucciones |
|---|---:|---:|---:|
| 4 KiB contiguo | 8 → 2 | 389 → 111 µs | 20.538 → 20.638 |
| 4 KiB fragmentado | 8 → 8 | 398 → 390 µs | 20.596 → 20.320 |
| 64 KiB contiguo | 128 → 19 | 6.131 → 1.127 µs | 320.866 → 299.722 |
| 64 KiB fragmentado | 128 → 128 | 6.286 → 6.303 µs | 324.218 → 319.146 |

Las instrucciones excluyen el bucle de espera al dispositivo. Agrupar ahorra
esperas, no trabajo del procesador: unos 48 µs por petición en este QEMU.

| Montaje | Peticiones | Tiempo |
|---|---:|---:|
| Imagen actual, 4 archivos | 4 | 219 µs |
| 8 archivos de 4 KiB, contiguos | 4 | 299 µs |
| Peor caso construido: cada clúster salta de sector de FAT | 132 | 7.186 µs |

Una caché de FAT mayor solo ayudaría en el último, que ningún uso actual produce.

Al guardar la nota domina el FLUSH: 2,4–2,7 ms de unos 3,2. Es la garantía de que
el dato está en el disco y no se toca.

## Cuándo reconsiderarlo

Si se amplía el tamaño de archivo. A 64 KiB contiguos agrupar divide el tiempo por
5,4 y el prototipo indica que cabe sin RAM adicional. Antes habría que decidir ese
límite, el coste de guardar cadenas más largas y la comprobación de clústeres
compartidos, que hoy compara cada clúster con todos los anteriores.

## Límites

La latencia es la de QEMU con la imagen en la caché del host. En una tarjeta o un
disco reales cada petición costará otra cosa, seguramente más, y agrupar valdría
más; pero seguiría sin haber lecturas que agrupar en el uso actual.
