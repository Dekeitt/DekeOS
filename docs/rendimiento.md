# Rendimiento frente a NanoOS

2026-12-30. dekeOS de 14.076 bytes frente al escritorio persistente de NanoOS `9e44ce4` (ReleaseSmall, sin registro por consola, 32 MiB). QEMU 8.2.2 con emulación (TCG) en x86-64. Se repite con `python3 tools/bench.py ../nano-os`.

| | ms dekeOS | ms NanoOS | | instr. dekeOS | instr. NanoOS | | órdenes GPU | disco |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Arrancar | 4.32 | 21.42 | 5.0× | 31072 | 259120 | 8.3× | 90 / 15 | 2 / 5 |
| Escribir una letra | 0.27 | 0.69 | 2.5× | 2946 | 16428 | 5.6× | 4.3 / 2 | 0 / 0 |
| Escribir en mitad de una nota de 3,7 KB | 0.51 | 0.84 | 1.7× | 11452 | 41350 | 3.6× | 10 / 3.4 | 0 / 0 |
| Borrar una letra | 0.23 | 0.55 | 2.4× | 3093 | 15676 | 5.1× | 4.3 / 2 | 0 / 0 |
| Nueva línea | 0.27 | 0.58 | 2.2× | 4214 | 18254 | 4.3× | 6.6 / 2 | 0 / 0 |
| Mover el cursor | 0.26 | 0.60 | 2.3× | 3092 | 16440 | 5.3× | 4 / 2 | 0 / 0 |
| Desplazar el texto, líneas completas | 0.78 | 1.35 | 1.7× | 122696 | 228379 | 1.9× | 29 / 8.1 | 0 / 0 |
| Desplazar el texto una línea | 0.79 | 1.18 | 1.5× | 29830 | 65257 | 2.2× | 29 / 8 | 0 / 0 |
| Desplazar a pantalla completa (NanoOS, en su ventana) | 0.25 | 1.19 | 4.8× | 4629 | 65329 | 14.1× | 10 / 8 | 0 / 0 |
| Cambiar de ventana | 0.25 | 0.64 | 2.6× | 4383 | 20910 | 4.8× | 7.3 / 3 | 0 / 0 |
| Tecla en la calculadora | 0.24 | 0.59 | 2.4× | 2291 | 12862 | 5.6× | 4 / 2 | 0 / 0 |
| Guardar una nota corta | 0.84 | 2.53 | 3.0× | 6479 | 47614 | 7.3× | 8 / 2 | 2 / 10 |
| Guardar una nota de 3,7 KB | 0.91 | 3.33 | 3.7× | 8228 | 70014 | 8.5× | 8 / 2 | 2 / 17 |

Los milisegundos solo se comparan dentro de esta tabla: el ordenador de las medidas rinde distinto según el día, y las versiones anteriores de este documento daban cerca del doble para los dos sistemas.

Tiempos: medianas de 40 repeticiones por acción en 4 máquinas, y de 20 arranques. Las columnas de órdenes y disco van en el orden dekeOS / NanoOS.

| | dekeOS | NanoOS |
|---|---:|---:|
| Imagen | 14.076 B | 86.664 B |
| RAM mínima comprobada | 24 KiB (16 no arranca) | 216 KiB (208 no arranca) |
| Instrucciones en 5 s de reposo | 0 | 0 |

Con 216 KiB, su mínimo, NanoOS arranca igual: 21,5 ms y 249.061 instrucciones.

## Cómo se mide

- **Tiempo:** de «QEMU recibe la tecla» a «la GPU atiende la última orden de enseñar», con la hora que pone QEMU a cada suceso. Una primera versión cronometraba desde fuera y daba unos 2,1 ms a los dos: medía sobre todo el ida y vuelta con QEMU.
- **Instrucciones:** diferencia entre una máquina que hace la acción diez veces y otra igual que no la hace. Incluyen soltar la tecla.
- Los dos guardan de forma duradera: NanoOS con FLUSH y dekeOS con escritura directa.

## Qué dicen

- Donde más gana dekeOS es en arrancar y guardar. Guardar son dos escrituras, mida lo que mida la nota; NanoOS lee y escribe FAT y directorio.
- Al escribir hace unas 6 veces menos instrucciones, pero responde solo 2,5 veces antes: el resto del tiempo es de QEMU.
- **Desplazar el texto en su ventana** es donde menos gana (1,5 veces). A pantalla completa son 4,8, porque se mueve la vista de la GPU ([ADR 0002](adr/0002-pantalla-completa.md)). No es cálculo: la banda donde se dibuja solo admite dos filas de texto, y cada vez que se llena la CPU duerme hasta que la GPU la lee. Son unas 11 esperas de 60 µs.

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
