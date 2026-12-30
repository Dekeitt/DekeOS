# Prototipo: desplazar moviendo la vista de la GPU

2026-12-30, rama `prototipo-desplazamiento`. **No está en `main` y pasa el límite de 12 KiB.**

F11 abre el editor a pantalla completa (52×24 letras); F11 o Tab vuelven a las ventanas. La imagen de la GPU mide 320×480 y se usa como un anillo: todo se dibuja dos veces, a 240 filas de distancia, así que cualquier trozo de 240 es una vista continua. Desplazar una fila es un `SET_SCANOUT` y dibujar la fila que entra.

`zig build -Dpan=false` da el mismo editor repintándolo todo, para comparar.

## Desplazar una fila

Mediana de 60 repeticiones, máquinas de una en una y en orden alterno, QEMU 8.2.2. Nota de 3.780 bytes.

| | Líneas cortas | Líneas llenas | Órdenes GPU | Instrucciones (cortas / llenas) |
|---|---:|---:|---:|---:|
| Ventana (`main`) | 1,61 ms | 1,82 ms | 29 | 28.625 / 146.371 |
| Completa, repintando | 2,29 ms | 3,00 ms | 67 | 36.562 / 139.452 |
| Completa, moviendo la vista | **0,56 ms** | **0,83 ms** | **10** | **4.604 / 71.517** |

Las 71.517 que quedan con líneas llenas no son dibujo: es el recorrido hacia atrás del párrafo, ya anotado en la bitácora.

## Coste

- Imagen: 12.268 → 13.404 bytes. RAM del invitado: 80 bytes más; sigue arrancando con 24 KiB. La GPU guarda 300 KiB más, fuera de la RAM del invitado.
- En modo ventana, entre un 4 y un 12 % más de instrucciones por acción. En tiempo no se distingue del ruido.

## Comprobado

- 26 secuencias de teclas y clics al azar: la pantalla es idéntica con y sin mover la vista (20 en QEMU 8.2.2 y 6 en 10.0.17). El comprobador falla si se quita la copia del anillo o la corrección de lo pendiente.
- 26 de 27 pruebas. La que falla es `test_memory`, por el límite de 12 KiB.

## Sin comprobar

- Solo QEMU sin ventana. Con una pantalla real conectada, `SET_SCANOUT` la refresca entera, y ese coste no está medido.
- Solo ayuda a pantalla completa. Saltos de varias filas y borrados que muevan la vista más de una siguen repintando.
- El modo no se guarda en la sesión ni tiene pruebas propias en `tests/`.
