# Hito 34 — Editor más grande, menos RAM y primera medida en ARM64 real

Decisiones en el [ADR 0035](adr/0035-window-parts-shared-queues.md). Se comparan `main`
(`ab746d7`, hito 33) y esta rama. ReleaseSmall; QEMU TCG salvo donde se diga.

![Captura real de QEMU](capturas/hito-34-qemu.png)

| | Antes | Ahora |
|---|---:|---:|
| Texto visible en el editor | 2 × 20 | **14 × 24** |
| RAM en uso con el escritorio abierto | 256 KiB | **244 KiB** |
| Páginas libres con 256 KiB de RAM | 0 | 3 |
| Mínimo que arranca en QEMU | 256 KiB | 248 KiB |
| Píxeles enviados al escribir una letra | 35 | 35 |
| Bytes enviados al cambiar de ventana (mediana) | 36.608 | 25.520 |
| Instrucciones de arranque | 239.571 | 256.163 |
| Sesión completa de prueba, con `log` | 513.035 | 537.304 |

El arranque hace un 7 % más de trabajo y la sesión un 5 %: hay 8,4 veces más texto que
componer, comparar y validar.

## De dónde salen los 12 KiB

- **8 KiB**: GPU, teclado y ratón comparten una página de colas. Suman 3.328 bytes y
  ocupaban tres páginas.
- **4 KiB**: la pila de arranque optimizada pasa de 16 a 12 KiB. La sesión usa 7,5. La
  cadena de llamadas más larga del ejecutable, más una excepción encima, suma 8,5; con
  8 KiB no cabría. En Debug sigue en 32.

El programa del editor sigue en una página: 4.014 de 4.096 bytes.

## ARM64 real

No hay placa. Los ejecutores ARM64 de GitHub sí son silicio real (Neoverse-N2), pero
**no ofrecen `/dev/kvm`**, así que el kernel entero no puede arrancar ahí con
hardware. Lo que sí se puede es ejecutar sus rutinas como proceso de Linux, compiladas
igual que en el kernel. [Ejecución 52565478386](https://github.com/Dekeitt/nano-os/actions/runs/52565478386),
mediana de siete procesos:

| Rutina | Referencia | Kernel | Veces |
|---|---:|---:|---:|
| Borrar una página | 1.213 ns | 37,7 ns | 32 |
| Copiar una página | 1.515 ns | 53,0 ns | 29 |
| Copiar un sector de 512 bytes | 195 ns | 8,3 ns | 24 |
| Copiar un mensaje de 64 bytes | 25,6 ns | 3,8 ns | 6,7 |
| Rellenar una franja de 320 × 24 | 2.268 ns | 292 ns | 7,8 |

La referencia es `compiler_rt`; en el relleno, un bucle por píxel. Además:

- Pintar por franjas un escritorio entero lleno de texto cuesta 17,2 µs, y de una vez
  en 300 KiB, 17,8. La RAM ahorrada en el hito 32 no cuesta tiempo de pintado.
- Comprobar que una página está a cero cuesta 51 ns.
- Dos teclas en una nota de 4.000 letras, con sus mensajes, 1,1 µs.

```
zig build native-bench
python3 benchmarks/native_arm64.py zig-out/bin --output nativo.json   # solo en ARM64
```

**No es una medida del kernel en una placa.** Quedan fuera excepciones, cambio de
contexto, MMU, TLB, ASID, cachés compartidas con dispositivos y VirtIO. Neoverse-N2 es
un núcleo de servidor: en un Cortex-A53 los tiempos serán mayores y las proporciones
pueden cambiar. Para eso está preparado `benchmarks/kvm_profile.py`, que exige una
máquina ARM64 con `/dev/kvm`.

## Verificación

- 152/152 pasos en Small y 151/151 en Debug, con 140 pruebas nativas.
- La sesión de nota llena sube catorce filas hasta desplazar el texto entero, exacta
  píxel a píxel.
- La sesión comprueba ahora desde QEMU que los cuatro dispositivos quedan apagados
  cuando su memoria ya se ha devuelto.
- Sesiones completas con 248, 256 y 512 KiB, y 8 y 32 MiB.
- Doce errores introducidos a propósito, todos detectados. Una pila de 8 KiB se
  escapaba en la primera pasada; ahora la rechaza el validador del ejecutable.
- Los pasos de benchmark de CI pasan en local. NanoBench: 158 cifras exactas, ninguna
  peor que en `main`.

## Límites

- La variante de control del benchmark de GPU repintaba la ventana entera por letra.
  Su coste crecía con la ventana y NanoBench lo contaba como regresión. Ahora repinta
  líneas enteras, una comparación más exigente para la versión normal.
- QEMU redondea la RAM a 8 KiB: 248 funciona y 240 no.
- Quedan 82 bytes en la página del editor, 84 en la de código del kernel y 4 en la de
  constantes. Pasarse en cualquiera cuesta 4 KiB.
- La cota de la pila sale de recorrer el ejecutable: vale mientras no haya recursión ni
  llamadas indirectas, y hoy no las hay en esa imagen.
