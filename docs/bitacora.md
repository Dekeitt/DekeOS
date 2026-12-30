# Bitácora

## 2026-12-29: primera versión

Verificado en QEMU 8.2.2 y 10.0.17 (x86-64, TCG), 27 de 27 pruebas en ambos.

Qué cubren:

- **Editor:** 900 acciones aleatorias comparadas con un modelo en Python, leyendo el resultado del disco.
- **Repintado:** tras editar, arrastrar o solapar, la pantalla debe ser idéntica a la de un arranque desde cero.
- **Disco:** cortes de corriente, escrituras a medias, errores de escritura, copias y notas dañadas, sesiones con basura y CRC correcto, solo lectura, disco ajeno (no se toca) y sin disco.
- **Fallo:** un salto a una dirección inválida acaba en un reinicio con la sesión intacta.
- **Memoria:** arranca con 24 KiB y no con 16. QEMU redondea a múltiplos de 8 KiB; el enlace usa 24.144 bytes. La pila llegó a 624 de 1.024 bytes en 300 acciones aleatorias.

Para comprobar las propias pruebas se introdujeron diez errores a propósito. Tres no se detectaban (nota dañada, orden de ventanas imposible y reintento tras un error de escritura); se reforzaron esas pruebas y ahora se detectan los diez.

Fallos encontrados por el camino:

- `main` reservaba 4 KiB de pila al copiar la nota entera. Lo descubrió el hueco sin mapear en el primer arranque.
- El enlazador había descartado el vector de fallos.
- Un segundo movimiento del ratón antes de que la GPU leyera el primero podía dejar el puntero sin forma. Visto al revisar el código, no en una prueba.
- Con el anfitrión cargado, 400 teclas seguidas perdían 4: la cola tenía 16 huecos. Ahora tiene 32, que son 8 teclas de golpe.

Las dos primeras ejecuciones de la CI fallaron (26 de 27), siempre porque las pruebas esperaban un tiempo fijo y aquella máquina es más lenta: 20 teclas de golpe en una cola en la que caben 8, y una captura hecha antes de repintar «guardado». Al sobrecargar esta máquina para reproducirlo salió un tercer caso: una tecla enviada microsegundos después de un clic puede adelantarlo e ir a la ventana anterior, porque teclado y ratón tienen colas distintas. Las pruebas ya no esperan a ojo: miran en la memoria de la máquina si el sistema ha leído la entrada.

Medidas: en [rendimiento.md](rendimiento.md). Se repiten con `tools/bench.py` y `tools/count.py`. Los tiempos son de un emulador y no predicen los de una placa.

## 2026-12-30: menos órdenes a la GPU

Cambiar de ventana manda 7 órdenes en vez de 58. Medidas, y lo que se probó y se descartó, en [rendimiento.md](rendimiento.md). 27 de 27 pruebas en QEMU 8.2.2 y 10.0.17. La prueba de ventanas ahora también las sube con el teclado sin arrastrarlas; con eso detecta los cinco errores introducidos a propósito en el código nuevo.

## 2026-12-30: editor a pantalla completa

Decisión y medidas en el [ADR 0002](adr/0002-pantalla-completa.md). 33 de 33 pruebas en QEMU 8.2.2 (también con 20 a la vez) y 10.0.17.

- Las seis pruebas nuevas comparan la pantalla con la de un reinicio, cuentan las órdenes al desplazar y cubren el ratón, el cambio de modo y el error al guardar.
- Su primera versión dejaba pasar cinco de ocho errores introducidos a propósito: casi no desplazaban. Reforzadas, detectan los siete que quedan; el octavo quitaba una comprobación de un caso imposible, y se quitó.
- Revisando el prototipo aparecieron tres fallos que sus pruebas no veían: un error de disco no se mostraba, una ventana cogida con el ratón seguía moviéndose debajo y el modo no se recordaba.

## 2026-12-30: un Arkanoid

F12 entra y sale. 38 de 38 pruebas en QEMU 8.2.2 (también con 20 a la vez) y 10.0.17.

- **Tamaño:** la primera versión ocupaba 2.064 bytes, más del doble de lo previsto, y pasaba el límite por 1.164. La definitiva deja la imagen en 14.076, 640 más que antes, y la RAM enlazada en 24.272. El juego se simplificó, y además se recuperó sitio en el resto del sistema: qué funciones se copian dentro de quien las llama se eligió midiendo las 102, y las tablas del teclado ocupan ahora un hueco de 256 bytes que se desperdiciaba antes del vector de fallos.
- **Coste para lo demás:** entre un 0 y un 6 % más de instrucciones por acción.
- **Reloj:** solo hay un temporizador. Al entrar se guarda en el acto, y así queda libre para la bola.
- **Pruebas:** se lee el estado de la partida en la memoria de la máquina, un modelo en Python dibuja cómo debería verse y se compara con la pantalla durante 12 segundos de juego. Detectan siete errores introducidos a propósito. Un octavo mostró que sobraba una línea, y se quitó.

## 2026-12-30: CHIP-8

Decisión, variante y medidas en el [ADR 0003](adr/0003-chip8.md). 48 de 48 pruebas en QEMU 8.2.2 (también con 20 a la vez) y 10.0.17.

- **Contra una referencia:** seis programas al azar de 800 instrucciones dan los mismos registros, la misma memoria y la misma pantalla que un intérprete en Python escrito aparte.
- **Batería externa** ([chip8-test-suite](https://github.com/Timendus/chip8-test-suite) 4.3, ejecutada a mano y no incluida, porque es GPL): bien los dos logotipos, instrucciones, acarreos y teclado. La de peculiaridades coincide con lo elegido.
- **Aislamiento:** programas que recorren 64 KiB de direcciones, llaman o vuelven sin fin o son basura al azar no cambian ni el disco ni la sesión.
- De once errores introducidos a propósito se detectan diez. El otro quitaba el recorte de la pila: el índice se pisa a sí mismo y no llega a salir de la zona de CHIP-8.
- La primera versión pasaba de 16 KiB por 573 bytes: borrar la pantalla había arrastrado un `memset` de 544.
- No se ha probado ningún juego clásico, solo el propio y la batería.

## Pendiente

- Un párrafo de miles de letras sin saltos se recorre entero hacia atrás en cada tecla (unas 122.600 instrucciones al desplazar una nota de 3,7 KB así).
- Mover el cursor sin escribir no se guarda hasta el siguiente cambio.
- Quedan 163 bytes hasta el límite de imagen y 240 de RAM.
- Medir el desplazamiento a pantalla completa con una pantalla conectada.
- Ninguna prueba en hardware físico ni con KVM.
- Las colas suponen que el dispositivo completa en orden (ADR 0001).
- Entre un clic y una tecla separados por microsegundos no se garantiza el orden.
- Más de 8 teclas mientras el sistema está ocupado se pierden: es lo que cabe en la cola.
