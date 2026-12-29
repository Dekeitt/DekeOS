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

La primera ejecución de la CI falló (26 de 27): la prueba de la calculadora mandaba 20 teclas de golpe a una cola en la que caben 8, y en una máquina más lenta se perdían. Las pruebas miran ahora en la memoria de la máquina si el sistema ya ha leído la entrada antes de mandar más. Con eso pasan también con 14 máquinas a la vez en 4 núcleos.

Medidas: en el [README](../README.md). Se repiten con `tools/race.py` y `tools/count.py`. Los tiempos son de un emulador y no predicen los de una placa.

Pendiente:

- Ninguna prueba en hardware físico ni con KVM.
- Las colas suponen que el dispositivo completa en orden (ADR 0001).
- Más de 8 teclas mientras el sistema está ocupado se pierden: es lo que cabe en la cola.
