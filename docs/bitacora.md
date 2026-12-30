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

## Pendiente

- Un párrafo de miles de letras sin saltos se recorre entero hacia atrás en cada tecla (146.297 instrucciones al desplazar una nota de 3,7 KB así).
- Quedan 20 bytes hasta el límite de imagen: lo próximo que se añada exige recortar o cambiarlo en un ADR.
- Ninguna prueba en hardware físico ni con KVM.
- Las colas suponen que el dispositivo completa en orden (ADR 0001).
- Entre un clic y una tecla separados por microsegundos no se garantiza el orden.
- Más de 8 teclas mientras el sistema está ocupado se pierden: es lo que cabe en la cola.
