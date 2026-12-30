# ADR 0004: banda más ancha, colas sin orden y entrada adelantada

Estado: aceptada. Fecha: 2026-12-30.

## Contexto

La issue [nano-os#50](https://github.com/Dekeitt/nano-os/issues/50) pide cuatro mejoras para dekeOS sin mover sus límites (16 KiB de imagen, 24 KiB de RAM) ni cambiar el reposo por espera activa. Quedaban 163 bytes de imagen y 240 de RAM.

## Decisión

**Párrafos largos.** El principio de una fila se busca hacia atrás de 16 en 16 bytes. No hay índice que mantener ni RAM que gastar.

**Banda de dibujo.** La imagen de la GPU mide 468 píxeles de ancho, aunque se vean 320. En la banda caben así tres filas del editor en ventana (156 píxeles) y no dos. Los 4.144 bytes que cuesta salen de los rellenos: la línea de cada color era de 320 píxeles y ahora es un trozo de 64 que la lista de tramos repite cinco veces por fila. El último se pasa de largo por la parte que no se ve. Los colores van por orden de uso, porque QEMU recorre la lista desde el principio en cada relleno.

**Orden de las colas.** Un descriptor se reutiliza cuando el dispositivo lo devuelve, por su número, y no por su posición. Vale para cualquier dispositivo, así que no hace falta negociar `VIRTIO_F_IN_ORDER`. El disco no cambia: solo tiene una petición en vuelo.

**Entrada.** Al despertar esperando al disco o a la GPU, lo que haya llegado del teclado y del ratón pasa a una cola común de 32 sucesos. Si se llena, el resto espera en la cola de su dispositivo.

## Medidas

QEMU 8.2.2, TCG, cuatro tandas alternadas (antes, después, antes, después) de 40 repeticiones. Medianas de cada tanda:

| | Antes | Después |
|---|---:|---:|
| Desplazar en ventana, líneas completas | 0,98 / 1,04 ms | 0,84 / 0,83 ms |
| Desplazar en ventana, líneas cortas | 0,97 / 0,95 ms | 0,79 / 0,78 ms |
| Arrancar | 4,89 / 4,93 ms | 5,23 / 5,35 ms |
| Esperas a la GPU al desplazar (completas / cortas) | 11 / 11 | 7 / 6 |
| Instrucciones: desplazar, líneas completas | 122.752 | 42.187 |
| Instrucciones: mover el cursor en un párrafo de 3,7 KB | 112.632 | 14.200 |
| Instrucciones: repintar a pantalla completa | 94.078 | 49.495 |
| Instrucciones: guardar una nota corta | 6.617 | 6.908 |
| Instrucciones: mover el ratón | 336 | 389 |
| Teclas que caben mientras se guarda | 8 | 24 |

Las órdenes a la GPU no cambian y el reposo sigue en cero instrucciones. En las demás acciones la diferencia de tiempo no se distingue del ruido.

## Consecuencias

- Imagen: de 16.221 a 16.336 bytes; quedan 48. RAM enlazada: de 24.336 a 24.528; quedan 48. **Lo siguiente que se añada tendrá que quitar algo o cambiar un límite.**
- **Arrancar es más lento:** entre 0,1 y 0,4 ms según la tanda, porque la lista de tramos pasa de 129 a 641 elementos.
- Se supone que la GPU *ejecuta* las órdenes de una cola como si fueran en orden; lo que ya no se supone es que *avise* en orden.
- Con dos posiciones del puntero sin devolver no se manda una tercera. Una GPU que lea la orden mucho antes de devolverla enseñaría la penúltima hasta el siguiente movimiento. En QEMU no pasa: lee y devuelve a la vez.
- Los errores que devuelva la GPU se siguen ignorando: no hay dónde enseñarlos.

## Alternativas descartadas

- **Índice de líneas:** RAM y código para algo que ya cuesta 250 pasos en el peor caso.
- **Rellenos de 16 filas:** acortan la lista, pero añaden órdenes (de 90 a 127 al arrancar, de 72 a 98 al repintar) y no ganan tiempo.
- **Trozos de 80 píxeles:** una lista más corta, pero ahorran 256 bytes menos y no queda sitio para la cola de entrada.
- **Colas de 64 sucesos:** 1.088 bytes por dispositivo.
- **Vaciar la entrada también entre suceso y suceso:** mover el ratón costaba 516 instrucciones.
