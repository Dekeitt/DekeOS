# Rendimiento frente a NanoOS

2026-12-30. dekeOS de 11.722 bytes frente al escritorio persistente de NanoOS `9e44ce4` (ReleaseSmall, sin registro por consola, 32 MiB). QEMU 8.2.2 con emulación (TCG) en x86-64. Se repite con `python3 tools/bench.py ../nano-os`.

| | ms dekeOS | ms NanoOS | | instr. dekeOS | instr. NanoOS | | órdenes GPU | disco |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Arrancar | 6.88 | 33.58 | 4.9× | 33582 | 259254 | 7.7× | 103 / 15 | 2 / 5 |
| Escribir una letra | 0.46 | 1.13 | 2.5× | 2800 | 16420 | 5.9× | 5.3 / 2 | 0 / 0 |
| Escribir en mitad de una nota de 3,7 KB | 0.75 | 1.39 | 1.9× | 13842 | 41300 | 3.0× | 12 / 3.4 | 0 / 0 |
| Borrar una letra | 0.48 | 1.13 | 2.4× | 2980 | 15659 | 5.3× | 5.3 / 2 | 0 / 0 |
| Nueva línea | 0.48 | 1.14 | 2.4× | 3936 | 18281 | 4.6× | 11 / 2 | 0 / 0 |
| Mover el cursor | 0.43 | 1.22 | 2.8× | 3103 | 16474 | 5.3× | 5 / 2 | 0 / 0 |
| Desplazar el texto una línea | 1.32 | 2.09 | 1.6× | 39998 | 65291 | 1.6× | 35 / 8 | 0 / 0 |
| Cambiar de ventana | 1.11 | 1.22 | 1.1× | 15785 | 20910 | 1.3× | 58 / 3 | 0 / 0 |
| Tecla en la calculadora | 0.44 | 1.12 | 2.6× | 3178 | 12826 | 4.0× | 4 / 2 | 0 / 0 |
| Guardar una nota corta | 1.86 | 5.37 | 2.9× | 6624 | 47629 | 7.2× | 9 / 2 | 2 / 10 |
| Guardar una nota de 3,7 KB | 2.03 | 7.62 | 3.8× | 8364 | 70002 | 8.4× | 9 / 2 | 2 / 17 |

Tiempos: medianas de 40 repeticiones por acción en 4 máquinas, y de 20 arranques. Las columnas de órdenes y disco van en el orden dekeOS / NanoOS.

| | dekeOS | NanoOS |
|---|---:|---:|
| Imagen | 11.722 B | 86.664 B |
| RAM mínima comprobada | 24 KiB (16 no arranca) | 216 KiB (208 no arranca) |
| Instrucciones en 5 s de reposo | 0 | 0 |

Con 216 KiB, su mínimo, NanoOS arranca igual: 33,1 ms y 248.927 instrucciones.

## Cómo se mide

- **Tiempo:** de «QEMU recibe la tecla» a «la GPU atiende la última orden de enseñar», con la hora que pone QEMU a cada suceso. Una primera versión cronometraba desde fuera y daba unos 2,1 ms a los dos: medía sobre todo el ida y vuelta con QEMU.
- **Instrucciones:** diferencia entre una máquina que hace la acción diez veces y otra igual que no la hace. Incluyen soltar la tecla.
- Los dos guardan de forma duradera: NanoOS con FLUSH y dekeOS con escritura directa.

## Qué dicen

- Donde más gana dekeOS es en arrancar y guardar. Guardar son dos escrituras, mida lo que mida la nota; NanoOS lee y escribe FAT y directorio.
- Al escribir hace unas 6 veces menos instrucciones, pero responde solo 2,5 veces antes: el resto del tiempo es de QEMU.
- **Cambiar de ventana es casi un empate** (1,1 veces). dekeOS repinta dos ventanas enteras y manda 58 órdenes a la GPU; NanoOS manda 3. La calculadora, con dos órdenes por tecla, es lo que más pesa.
- **Desplazar el texto** solo mejora 1,6 veces, por lo mismo: se vuelve a dibujar todo el texto visible.

## Qué no dicen

- No predicen una placa real. Un dispositivo en el que cada orden de GPU sea cara favorecería a NanoOS, que usa muchas menos.
- El trabajo no es idéntico. La ventana del editor de dekeOS enseña 26×21 letras y la de NanoOS 24×14. NanoOS aísla cada aplicación en su proceso y usa FAT16; dekeOS no hace ninguna de las dos cosas, y de ahí sale parte de la ventaja.
- Abrir un archivo no se compara: NanoOS enseña un extracto y dekeOS abre la nota para editarla.
