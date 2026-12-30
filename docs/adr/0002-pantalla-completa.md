# ADR 0002: editor a pantalla completa y límite de 14 KiB

Estado: aceptada. Fecha: 2026-12-30.

## Contexto

Desplazar el texto era lo que menos ganaba a NanoOS: 1,5 veces. El tiempo no se iba en calcular, sino en dibujar 21 filas en una banda donde caben dos y esperar a la GPU cada vez que se llena.

## Decisión

F11 abre el editor a pantalla completa (52×24 letras) y desplaza como la Game Boy: moviendo la vista, no el dibujo.

La imagen de la GPU mide 320×480 y se usa como un anillo. A pantalla completa todo se dibuja dos veces, a 240 filas de distancia, así que cualquier trozo de 240 filas es una vista continua. Desplazar una fila es un `SET_SCANOUT` y dibujar la fila que entra. La altura de fila es 10 píxeles, divisor de 240, para que ningún texto quede partido en el borde del anillo.

El modo se guarda en un byte de la sesión que en los discos anteriores vale cero. Como no hay barra donde avisar, un error al guardar devuelve a las ventanas.

**El límite de imagen pasa de 12 a 14 KiB.** El de RAM sigue en 24 KiB.

## Medidas

Nota de 3.780 bytes, mediana de 60 repeticiones, máquinas de una en una y en orden alterno. La fila «repintando» es el mismo editor sin mover la vista.

| Desplazar una fila | Líneas cortas | Líneas llenas | Órdenes GPU | Instrucciones (cortas / llenas) |
|---|---:|---:|---:|---:|
| Ventana | 1,61 ms | 1,82 ms | 29 | 28.625 / 146.371 |
| Completa, repintando | 2,29 ms | 3,00 ms | 67 | 36.562 / 139.452 |
| Completa, moviendo la vista | 0,56 ms | 0,83 ms | 10 | 4.604 / 71.517 |

## Consecuencias

- La imagen crece de 12.268 a 13.436 bytes: quedan 900 hasta el límite. La RAM enlazada, de 24.160 a 24.224 bytes.
- La GPU guarda 300 KiB más, fuera de la RAM del sistema.
- En modo ventana, casi todas las acciones gastan entre un 4 y un 13 % más de instrucciones. En tiempo no se distingue del ruido.
- Los movimientos de más de una fila siguen repintando.
- **Sin medir:** con una pantalla real conectada, `SET_SCANOUT` la refresca entera. Las medidas son sin pantalla.

## Alternativas descartadas

- **Desplazar así las ventanas:** la vista es la pantalla entera; se movería todo.
- **Una segunda banda de dibujo:** 9 KiB de RAM para quitar la mitad de las esperas. Estimado, no medido.
- **Esperar a la GPU sin dormir:** un 21 % menos al desplazar, a costa de tener la CPU ocupada.
