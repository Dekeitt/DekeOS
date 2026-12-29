# Hito 31 — Archivos de hasta 64 KiB

Pone en práctica el [diseño 32](32-file-replace-design.md) y el
[ADR 0032](adr/0032-file-replace.md), por entregas.

## Entrega 1: leer

- Hasta 64 KiB por archivo (antes 4), guardado como un máximo de ocho tramos.
- Hasta 7 sectores contiguos por petición, los que caben en la página DMA.
- No cambia nada de lo que se escribe en el disco.

Lecturas de 256 B, ReleaseSmall, 32 MiB, QEMU TCG. Mediana de 27 muestras en tres
arranques alternados; las instrucciones excluyen la espera al dispositivo:

| Archivo | Peticiones | Tiempo | Instrucciones |
|---|---:|---:|---:|
| 4 KiB contiguo | 8 → 2 | 386 → 99 µs | 4.769 → 3.458 |
| 4 KiB en ocho tramos | 8 → 8 | 384 → 383 µs | 4.756 → 4.879 |
| 64 KiB contiguo | no se aceptaba → 19 | 952 µs | 49.270 |
| Montaje, 2 archivos de 4 KiB | 4 → 4 | 197 → 201 µs | 11.913 → 11.718 |

Los archivos actuales del escritorio ocupan uno o dos sectores sueltos: ahí no hay
diferencia. **Coste:** 292 B de código, que estrenan página en la imagen
persistente (4 KiB de RAM). La tabla de archivos sigue en 448 B.

### Caché en la página DMA

Los sectores leídos por adelantado se sirven desde la propia página DMA. El driver
los olvida al empezar cualquier petición y al reiniciarse, y solo los publica
cuando la lectura termina bien. Escribir relee siempre el sector.

### Qué se rechaza

Más de 64 KiB, más de ocho tramos, cadena más corta o más larga que el tamaño,
ciclos y clústeres compartidos. Todo volumen aceptado antes sigue siéndolo.

### Verificación

- Siete pruebas nativas nuevas: límites, ciclos, solapes, final del volumen y
  fallo de lectura. El dispositivo simulado machaca su página en cada petición,
  para detectar cualquier uso de datos viejos.
- En QEMU, un archivo de 64 KiB y otro de ocho tramos se comparan enteros, con 54
  lecturas exactas en la sesión y la imagen del host intacta.
- 135/135 pasos en Small, 134/134 en Debug, benchmarks de CI en local.

TCG no mide hardware; un disco real tendrá otras latencias.
