# dekeOS

Un sistema operativo con escritorio que ocupa **16.312 bytes** y funciona con **24 KiB de RAM**.
Nace de [NanoOS](https://github.com/Dekeitt/nano-os), pero no comparte su código: cambia la arquitectura entera.

![Escritorio de dekeOS](docs/escritorio.png)

Tiene ventanas que se mueven y se solapan, ratón, un editor con ocho notas, una calculadora, un Arkanoid y un intérprete de CHIP-8.
Todo se guarda solo: al volver a encender, cada ventana y cada nota están donde las dejaste, y el cursor, donde estaba al último cambio.

## Frente a NanoOS

Mismo ordenador, mismo QEMU 8.2.2, NanoOS del hito 36. Medianas:

| | dekeOS | NanoOS | |
|---|---:|---:|---:|
| Imagen | 16.312 B | 86.656 B | 5,3 veces menos |
| RAM mínima | 24 KiB | 216 KiB | 9 veces menos |
| Arrancar hasta el escritorio (sin contar QEMU) | 4,5 ms | 21,5 ms | 4,7 veces menos |
| Guardar una nota de 3,7 KB | 1,12 ms | 3,19 ms | 2,8 veces menos |
| Mostrar una letra escrita | 0,25 ms | 0,70 ms | 2,7 veces menos |
| Desplazar el texto una línea, en su ventana | 0,71 ms | 1,36 ms | 1,9 veces menos |
| Lo mismo con dekeOS a pantalla completa | 0,30 ms | 1,38 ms | 4,6 veces menos |
| Cambiar de ventana | 0,32 ms | 0,75 ms | 2,4 veces menos |

Tabla completa, método y límites en [docs/rendimiento.md](docs/rendimiento.md).

## Cómo lo consigue

- **No se carga.** La imagen se ejecuta donde está, en la flash. No hay cargador, ni copia, ni ELF.
- **No tiene la pantalla en memoria.** Un fotograma de 320×240 son 300 KiB. La GPU lee de una lista de tramos en la que muchas filas apuntan a la misma línea de color: rellenar un rectángulo es una orden, y la CPU no escribe ni un píxel.
- **El ratón no repinta nada.** Es un puntero por hardware: moverlo cuesta unas 390 instrucciones.
- **A pantalla completa, desplazar no es repintar.** Como en la Game Boy, se mueve la vista sobre una imagen más alta y solo se dibuja la fila que entra.
- **No hay procesos, llamadas al sistema ni manejadores de interrupciones.** Un bucle, y la CPU duerme entre sucesos.
- **El disco guarda la sesión, no archivos.** Se escribe siempre en el hueco libre y se cambia de sesión con un solo sector: un corte de corriente deja la versión anterior.
- **Un fallo es un reinicio.** Cualquier acceso inválido vuelve a arrancar desde ROM y recupera la sesión.

El razonamiento completo está en [docs/adr](docs/adr).

## Lo que se pierde

- **No hay aislamiento entre aplicaciones.** Un error en la calculadora reinicia todo. La memoria sí está protegida: el código no se puede modificar y los datos no se pueden ejecutar.
- No se pueden instalar programas nativos (sí de CHIP-8) ni leer discos FAT16. Las notas se sacan con `tools/disk.py`.
- Ocho notas de 4 KiB, texto ASCII (sin tildes ni eñes) y teclado estadounidense.
- Lo escrito en el último medio segundo, si no has pulsado F2, se pierde en un corte.
- **Solo se ha probado en QEMU**, no en una placa. Necesita pantalla, teclado, ratón y disco VirtIO.

¿Es el más pequeño del mundo? No se afirma: hay demostraciones gráficas que caben en un sector de arranque, y no se ha hecho un estudio comparativo. Lo medido es lo de la tabla.

## Usarlo

Hacen falta Zig 0.15.2, Python 3 y `qemu-system-aarch64`.

    zig build run      # abre una ventana; guarda en dekeos.img
    zig build test     # 54 pruebas de extremo a extremo
    zig build count    # instrucciones por función (requiere cc y aarch64-linux-gnu-nm)

| Tecla | Qué hace |
|---|---|
| Tab | cambia de ventana |
| F11 | abre el editor a pantalla completa; F11 o Tab vuelven |
| F5 | ejecuta la nota abierta, si es un programa de CHIP-8 |
| F12 | entra y sale del Arkanoid; la partida se queda donde estaba |
| F2 | guarda ya |
| Flechas, Inicio, Fin, Supr | mueven el cursor; en Archivo, arriba y abajo cambian de nota |
| C | en la calculadora, borra |

Las ventanas se arrastran por el título.

![Arkanoid](docs/juego.png)

En el Arkanoid, la pala sigue al ratón o a las flechas, y se saca con Espacio o un clic. Cada nivel va más rápido, hasta un tope. La partida no se guarda en el disco: se pierde al apagar.

## Programas de CHIP-8

![Lluvia](docs/chip8.png)

Un programa es una nota que empieza por `#`, escrita en hexadecimal; F5 la ejecuta, y F5 o Esc vuelven. `#` abre un comentario. Este dibuja un 8 y se queda ahí:

    # OCHO
    6008 F029 # la figura del 8
    D005      # en (8, 8)
    1206      # fin

Las 16 teclas están en `1234`, `QWER`, `ASDF` y `ZXCV`. En [programas/lluvia.txt](programas/lluvia.txt) hay un juego entero, y se pueden meter programas `.ch8` de hasta unos 2.000 bytes:

    python3 tools/disk.py put dekeos.img 2 < programas/lluvia.txt
    python3 tools/disk.py rom dekeos.img 3 TITULO < juego.ch8

No hay sonido, y los programas escritos para el CHIP-8 original de 1977 pueden fallar: qué variante es, en el [ADR 0003](docs/adr/0003-chip8.md).

## Notas y discos

    python3 tools/disk.py list dekeos.img
    python3 tools/disk.py get dekeos.img 1 > nota.txt
    python3 tools/disk.py put dekeos.img 1 < nota.txt    # con dekeOS apagado

dekeOS solo escribe en discos creados por `tools/disk.py`: cualquier otro lo deja intacto.

Licencia MIT, como NanoOS.
