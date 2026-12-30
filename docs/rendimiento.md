# Rendimiento frente a NanoOS

2026-12-30. dekeOS de 13.436 bytes frente al escritorio persistente de NanoOS `9e44ce4` (ReleaseSmall, sin registro por consola, 32 MiB). QEMU 8.2.2 con emulación (TCG) en x86-64. Se repite con `python3 tools/bench.py ../nano-os`.

| | ms dekeOS | ms NanoOS | | instr. dekeOS | instr. NanoOS | | órdenes GPU | disco |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Arrancar | 8.11 | 37.19 | 4.6× | 30761 | 259254 | 8.4× | 90 / 15 | 2 / 5 |
| Escribir una letra | 0.50 | 1.21 | 2.4× | 2901 | 16425 | 5.7× | 4.3 / 2 | 0 / 0 |
| Escribir en mitad de una nota de 3,7 KB | 0.80 | 1.57 | 2.0× | 11310 | 41293 | 3.7× | 10 / 3.4 | 0 / 0 |
| Borrar una letra | 0.55 | 1.23 | 2.3× | 3034 | 15682 | 5.2× | 4.3 / 2 | 0 / 0 |
| Nueva línea | 0.57 | 1.23 | 2.1× | 4096 | 18281 | 4.5× | 6.6 / 2 | 0 / 0 |
| Mover el cursor | 0.51 | 1.47 | 2.9× | 3040 | 16427 | 5.4× | 4 / 2 | 0 / 0 |
| Desplazar el texto, líneas completas | 1.71 | 2.55 | 1.5× | 122601 | 228384 | 1.9× | 29 / 8.1 | 0 / 0 |
| Desplazar el texto una línea | 1.59 | 2.28 | 1.4× | 29680 | 65332 | 2.2× | 29 / 8 | 0 / 0 |
| Desplazar a pantalla completa (NanoOS, en su ventana) | 0.57 | 2.35 | 4.1× | 4667 | 65310 | 14.0× | 10 / 8 | 0 / 0 |
| Cambiar de ventana | 0.52 | 1.54 | 2.9× | 4181 | 20923 | 5.0× | 7.3 / 3 | 0 / 0 |
| Tecla en la calculadora | 0.51 | 1.29 | 2.5× | 2240 | 12802 | 5.7× | 4 / 2 | 0 / 0 |
| Guardar una nota corta | 2.35 | 6.11 | 2.6× | 6062 | 47630 | 7.9× | 8 / 2 | 2 / 10 |
| Guardar una nota de 3,7 KB | 2.82 | 9.97 | 3.5× | 7837 | 69987 | 8.9× | 8 / 2 | 2 / 17 |

Tiempos: medianas de 40 repeticiones por acción en 4 máquinas, y de 20 arranques. Las columnas de órdenes y disco van en el orden dekeOS / NanoOS.

| | dekeOS | NanoOS |
|---|---:|---:|
| Imagen | 13.436 B | 86.664 B |
| RAM mínima comprobada | 24 KiB (16 no arranca) | 216 KiB (208 no arranca) |
| Instrucciones en 5 s de reposo | 0 | 0 |

Con 216 KiB, su mínimo, NanoOS arranca igual: 38,7 ms y 249.061 instrucciones.

## Cómo se mide

- **Tiempo:** de «QEMU recibe la tecla» a «la GPU atiende la última orden de enseñar», con la hora que pone QEMU a cada suceso. Una primera versión cronometraba desde fuera y daba unos 2,1 ms a los dos: medía sobre todo el ida y vuelta con QEMU.
- **Instrucciones:** diferencia entre una máquina que hace la acción diez veces y otra igual que no la hace. Incluyen soltar la tecla.
- Los dos guardan de forma duradera: NanoOS con FLUSH y dekeOS con escritura directa.

## Qué dicen

- Donde más gana dekeOS es en arrancar y guardar. Guardar son dos escrituras, mida lo que mida la nota; NanoOS lee y escribe FAT y directorio.
- Al escribir hace unas 6 veces menos instrucciones, pero responde solo 2,5 veces antes: el resto del tiempo es de QEMU.
- **Desplazar el texto en su ventana** es donde menos gana (1,4 veces). A pantalla completa son 4,1, porque se mueve la vista de la GPU ([ADR 0002](adr/0002-pantalla-completa.md)). No es cálculo: la banda donde se dibuja solo admite dos filas de texto, y cada vez que se llena la CPU duerme hasta que la GPU la lee. Son unas 11 esperas de 60 µs.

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
