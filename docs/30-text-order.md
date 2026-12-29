# Hito 30 — Orden de texto y consola silenciosa

Continúa el [hito 29](29-context-switch.md). El perfil señalaba el dibujo: cada
letra llegaba al kernel como varios rectángulos. Decisiones en el
[ADR 0031](adr/0031-text-order.md).

## Resultado

Instrucciones de invitado en QEMU TCG, escritorio persistente, ReleaseSmall, 32 MiB:

| Medida | H29 | H30 |
|---|---:|---:|
| Arranque hasta la primera pantalla | 533.255 | 366.940 (−31 %) |
| Sesión completa | 932.802 | 647.617 (−31 %) |
| Código de usuario en la sesión | 199.819 | 51.205 |
| Llamadas de dibujo, primera pantalla | 59 | 3 |
| Órdenes de dibujo, primera pantalla | 936 | 29 |
| Llamadas de dibujo al cambiar de foco | 7 | 2 |

El ELF persistente ocupa lo mismo (78.472 B). El compositor pierde una página en
la imagen `apps`; en la persistente le sobran 540 bytes para conseguirlo.

**Lo que no mejora:** el tiempo dentro del rasterizador. El kernel hace ahora el
trabajo de los glifos que hacía EL0: en la CI, medianas de 8/32/64 MiB, la
primera pantalla sube de 502–540 a 621–682 µs y editar una letra, de 5 a 7–8 µs.
Cambiar de foco baja de 41 a 38 µs. Desde la tecla hasta el fotograma no hay
diferencia al editar (2,6–2,7 ms). El ahorro está en las llamadas, la validación y
el código de usuario; los píxeles escritos son exactamente los mismos.

## Orden de texto

SVC 10 sigue recibiendo hasta 16 huecos de 16 bytes. Los cuatro bytes que antes
debían ser cero describen ahora un texto:

| Campo | Significado |
|---|---|
| `x, y, w, h` | Parte visible, en pantalla; cuenta para el límite de área |
| `color` | `0xRRGGBB` |
| `len` | Caracteres, 1–32; **cero significa rectángulo** |
| `scale` | 1 o 2 |
| `x`, `y` del texto | Desde el origen del texto a la esquina visible |

Los caracteres ocupan los huecos siguientes, rellenos con ceros. Un lote antiguo
sigue siendo válido y significa lo mismo. Se comprueba el lote entero antes de
tocar un píxel: huecos suficientes, ASCII imprimible, relleno a cero, escala y
recorte dentro del texto. La fuente 5×7 pasa del compositor al kernel.

## Registro por fotograma

`APPS: frame=…` se escribía en cada repintado: unos 45 bytes, casi 4 ms a 115.200
baudios en una placa real (cálculo, no medida). Ahora solo aparece si el kernel
arranca con `-append frame-log` (`log` desde el [hito 32](34-light-kernel.md)), leído de `/chosen/bootargs`. Las pruebas lo piden,
de modo que comprueban el mismo binario que se entrega. `zig build persistent` no.

## Sonda de plazo de disco

La prueba publica una lectura sin avisar al dispositivo y espera el plazo. Fallaba
a veces con el host cargado porque QEMU se notifica a sí mismo al activar
`ioeventfd`. Con 12 QEMU a la vez: 8 fallos de 72; con `ioeventfd=off`, 0 de 72.
Se desactiva solo en las sondas de plazo de disco y GPU.

## Comprobaciones

- El texto se contrasta en el host píxel a píxel con la fuente, en cada origen de
  recorte y a las dos escalas; la validación, en sus dos lados de cada límite.
- El escritorio H14 envía desde EL0 tres textos inválidos: seis rechazos exactos.
- Las capturas QMP se comparan completas con un oráculo que pinta por su cuenta.
- Una prueba nueva arranca sin opciones, exige la primera pantalla correcta y
  ninguna línea por fotograma; quitar la condición del kernel la hace fallar.

Son cuentas de instrucciones en TCG, no ciclos ni latencia de hardware.
