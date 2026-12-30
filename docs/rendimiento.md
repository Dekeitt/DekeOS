# Rendimiento frente a NanoOS

2026-12-30. dekeOS de 16.312 bytes frente al escritorio persistente de NanoOS `ea28ac2` (hito 36) (ReleaseSmall, sin registro por consola, 32 MiB). QEMU 8.2.2 con emulación (TCG) en x86-64. Se repite con `python3 tools/bench.py ../nano-os`.

| | ms dekeOS | ms NanoOS | | instr. dekeOS | instr. NanoOS | | órdenes GPU | disco |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Arrancar | 4.54 | 21.48 | 4.7× | 31714 | 247403 | 7.8× | 90 / 15 | 2+0+0 / 5+0+0 |
| Escribir una letra | 0.25 | 0.70 | 2.7× | 2898 | 16060 | 5.5× | 4.3 / 2 | 0+0+0 / 0+0+0 |
| Escribir en mitad de una nota de 3,7 KB | 0.46 | 0.84 | 1.8× | 11433 | 39880 | 3.5× | 10 / 3.4 | 0+0+0 / 0+0+0 |
| Borrar una letra | 0.28 | 0.64 | 2.3× | 2953 | 15429 | 5.2× | 4.3 / 2 | 0+0+0 / 0+0+0 |
| Nueva línea | 0.32 | 0.70 | 2.1× | 4074 | 18001 | 4.4× | 6.6 / 2 | 0+0+0 / 0+0+0 |
| Mover el cursor | 0.30 | 0.72 | 2.4× | 2958 | 16159 | 5.5× | 4 / 2 | 0+0+0 / 0+0+0 |
| Desplazar el texto, líneas completas | 0.82 | 1.50 | 1.8× | 42207 | 218452 | 5.2× | 29 / 8.1 | 0+0+0 / 0+0+0 |
| Desplazar el texto una línea | 0.71 | 1.36 | 1.9× | 29886 | 62841 | 2.1× | 29 / 8 | 0+0+0 / 0+0+0 |
| Desplazar a pantalla completa (NanoOS, en su ventana) | 0.30 | 1.38 | 4.6× | 4674 | 62832 | 13.4× | 10 / 8 | 0+0+0 / 0+0+0 |
| Cambiar de ventana | 0.32 | 0.75 | 2.4× | 4531 | 19333 | 4.3× | 7.3 / 3 | 0+0+0 / 0+0+0 |
| Tecla en la calculadora | 0.27 | 0.64 | 2.3× | 2366 | 12493 | 5.3× | 4 / 2 | 0+0+0 / 0+0+0 |
| Guardar una nota corta | 1.21 | 2.91 | 2.4× | 6868 | 44810 | 6.5× | 8 / 2 | 0+2+0 / 3+6+2 |
| Guardar una nota de 3,7 KB | 1.12 | 3.19 | 2.8× | 8642 | 62962 | 7.3× | 8 / 2 | 0+2+0 / 3+7+2 |

Tiempos: medianas de 40 repeticiones por acción en 4 máquinas, y de 20 arranques. Las columnas de órdenes y disco van en el orden dekeOS / NanoOS; el disco, como lecturas + escrituras + FLUSH. Antes no se contaban los FLUSH.

Los milisegundos solo se comparan dentro de esta tabla: el ordenador de las medidas rinde distinto según el día. Para comparar dekeOS con su versión anterior están las tandas alternadas del [ADR 0004](adr/0004-colas-y-banda.md).

## La cola

| ms | P95 dekeOS | máx. dekeOS | A/A dekeOS | P95 NanoOS | máx. NanoOS | A/A NanoOS |
|---|---:|---:|---:|---:|---:|---:|
| Arrancar | 5.26 | 5.76 | 0.95 | 25.59 | 25.89 | 1.00 |
| Escribir una letra | 0.91 | 1.44 | 1.14 | 1.36 | 1.56 | 1.00 |
| Escribir en mitad de una nota de 3,7 KB | 0.79 | 0.80 | 1.02 | 1.49 | 1.68 | 1.00 |
| Borrar una letra | 0.93 | 1.04 | 1.06 | 1.28 | 1.35 | 1.08 |
| Nueva línea | 0.88 | 1.06 | 1.10 | 1.46 | 2.65 | 0.96 |
| Mover el cursor | 0.76 | 0.92 | 1.12 | 1.32 | 1.41 | 1.15 |
| Desplazar el texto, líneas completas | 1.12 | 1.17 | 0.95 | 1.82 | 1.92 | 0.96 |
| Desplazar el texto una línea | 0.99 | 1.18 | 0.95 | 1.76 | 2.20 | 0.95 |
| Desplazar a pantalla completa (NanoOS, en su ventana) | 0.53 | 0.69 | 1.11 | 1.81 | 2.26 | 1.04 |
| Cambiar de ventana | 0.85 | 1.15 | 0.91 | 1.59 | 2.14 | 0.95 |
| Tecla en la calculadora | 0.56 | 0.76 | 0.91 | 0.90 | 1.05 | 1.14 |
| Guardar una nota corta | 1.87 | 2.17 | 1.03 | 4.58 | 5.43 | 1.04 |
| Guardar una nota de 3,7 KB | 2.08 | 3.20 | 0.96 | 5.40 | 6.16 | 0.99 |

Son las mismas muestras. Con 40 por acción el P99 sería el máximo, así que no se da. A/A divide la mediana de unas rondas entre la de las otras del mismo sistema: hasta un 15 % de diferencia es ruido.

## Tamaño y reposo

| | dekeOS | NanoOS |
|---|---:|---:|
| Imagen | 16.312 B | 86.656 B |
| RAM mínima comprobada | 24 KiB (16 no arranca) | 216 KiB (208 no arranca) |
| Instrucciones en 5 s de reposo | 0 | 0 |

Con 216 KiB, su mínimo, NanoOS arranca igual: 21,3 ms y 237.015 instrucciones.

## Cómo se mide

- **Tiempo:** de «QEMU recibe la tecla» a «la GPU atiende la última orden de enseñar», con la hora que pone QEMU a cada suceso. Una primera versión cronometraba desde fuera y daba unos 2,1 ms a los dos: medía sobre todo el ida y vuelta con QEMU.
- **Instrucciones:** diferencia entre una máquina que hace la acción diez veces y otra igual que no la hace. Incluyen soltar la tecla.
- Los dos guardan de forma duradera: NanoOS con FLUSH y dekeOS con escritura directa.

## Qué dicen

- Donde más gana dekeOS es en arrancar y guardar. Guardar son dos escrituras, mida lo que mida la nota; NanoOS lee y escribe FAT y directorio. Con las escrituras agrupadas de su hito 36, la ventaja en la nota larga baja de 3,9 a 2,8 veces.
- Al escribir hace casi 6 veces menos instrucciones, pero responde solo 2,7 veces antes: el resto del tiempo es de QEMU.
- **Desplazar el texto en su ventana** es donde menos gana (1,9 veces). A pantalla completa son 4,6, porque se mueve la vista de la GPU ([ADR 0002](adr/0002-pantalla-completa.md)). No es cálculo: la banda donde se dibuja solo admite tres filas de texto, y cada vez que se llena la CPU duerme hasta que la GPU la lee. Son 6 o 7 esperas; con dos filas eran 11 ([ADR 0004](adr/0004-colas-y-banda.md)).

## El juego

Arkanoid da 60 pasos por segundo. Cada uno son 3 órdenes a la GPU (fondo, bola y enseñar) y unas 2.800 instrucciones: unas 170.000 por segundo, también mientras la bola espera sobre la pala. Fuera del juego el reposo sigue siendo cero.

## Menos órdenes a la GPU (segunda versión, mismo día)

Medido con el mismo programa y las mismas repeticiones, antes y después:

| | Órdenes | Instrucciones | Tiempo |
|---|---:|---:|---:|
| Cambiar de ventana | 58 → 7 | 15.785 → 3.973 | 1,11 → 0,47 ms |
| Tecla en la calculadora | 4 → 4 | 3.178 → 2.084 | igual |
| Desplazar el texto | 35 → 29 | 39.998 → 28.550 | igual |
| Arrancar | 103 → 89 | 33.582 → 28.765 | igual, dentro del ruido |

- El borde ya no cambia de color, así que traer una ventana al frente repinta dos títulos y lo que estaba tapado.
- El teclado de la calculadora son cuatro franjas y cuatro textos, no 16 botones sueltos.
- El fondo del borde no se rellena si va a quedar cubierto.
- La rutina de letras usa `cmtst` y va desenrollada: un 28 % menos de instrucciones al desplazar.
- Dos filas completas del editor (312 píxeles) comparten banda; antes solo entraba una. En ese caso el tiempo baja de 2,01 a 1,49 ms.

La imagen creció de 11.722 a 12.268 bytes.

Probado y descartado:

- **Rellenos de 48, 64 y 96 filas** en vez de 32: sin mejora.
- **Esperar a la GPU en un bucle en vez de dormir:** desplazar baja de 1,35 a 1,06 ms y arrancar un 11 %, pero mantiene la CPU ocupada mientras espera, y lo que ahorra es el coste de despertar en el emulador.
- **Una segunda banda:** quitaría la mitad de las esperas a cambio de 9 KiB, más de un tercio de la RAM.

## Qué no dicen

- No predicen una placa real. Un dispositivo en el que cada orden de GPU sea cara favorecería a NanoOS, que usa muchas menos.
- El trabajo no es idéntico. La ventana del editor de dekeOS enseña 26×21 letras y la de NanoOS 24×14. NanoOS aísla cada aplicación en su proceso y usa FAT16; dekeOS no hace ninguna de las dos cosas, y de ahí sale parte de la ventaja.
- Abrir un archivo no se compara: NanoOS enseña un extracto y dekeOS abre la nota para editarla.
