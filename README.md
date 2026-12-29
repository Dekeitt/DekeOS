# dekeOS

Un sistema operativo con escritorio que ocupa **11.722 bytes** y funciona con **24 KiB de RAM**.
Nace de [NanoOS](https://github.com/Dekeitt/nano-os), pero no comparte su código: cambia la arquitectura entera.

![Escritorio de dekeOS](docs/escritorio.png)

Tiene ventanas que se mueven y se solapan, ratón, un editor con ocho notas y una calculadora.
Todo se guarda solo: al volver a encender, cada ventana, cada nota y el cursor están donde los dejaste.

## Frente a NanoOS

Mismo ordenador, mismo QEMU 8.2.2, 25 arranques intercalados (`tools/race.py`):

| | dekeOS | NanoOS | |
|---|---:|---:|---:|
| Imagen | 11.722 B | 86.664 B | 7,4 veces menos |
| RAM mínima | 24 KiB | 216 KiB | 9 veces menos |
| Primer fotograma (mediana, sin contar el arranque de QEMU) | 7,6 ms | 33,1 ms | 4,3 veces menos |
| Instrucciones hasta el escritorio | 28.744 | 248.210 | 8,6 veces menos |
| Instrucciones por letra escrita | 2.463 | 14.988 | 6 veces menos |

La imagen de NanoOS es su ELF completo (81.996 bytes sin cabeceras ni relleno) y se arrancó con 32 MiB. De los 7,6 ms, unos 4,8 los gasta QEMU aunque el sistema solo encienda la pantalla.

## Cómo lo consigue

- **No se carga.** La imagen se ejecuta donde está, en la flash. No hay cargador, ni copia, ni ELF.
- **No tiene la pantalla en memoria.** Un fotograma de 320×240 son 300 KiB. La GPU lee de una lista de tramos en la que muchas filas apuntan a la misma línea de color: rellenar un rectángulo es una orden, y la CPU no escribe ni un píxel.
- **El ratón no repinta nada.** Es un puntero por hardware: moverlo cuesta unas 345 instrucciones.
- **No hay procesos, llamadas al sistema ni manejadores de interrupciones.** Un bucle, y la CPU duerme entre sucesos.
- **El disco guarda la sesión, no archivos.** Se escribe siempre en el hueco libre y se cambia de sesión con un solo sector: un corte de corriente deja la versión anterior.
- **Un fallo es un reinicio.** Cualquier acceso inválido vuelve a arrancar desde ROM y recupera la sesión.

El razonamiento completo está en [docs/adr/0001-arquitectura.md](docs/adr/0001-arquitectura.md).

## Lo que se pierde

- **No hay aislamiento entre aplicaciones.** Un error en la calculadora reinicia todo. La memoria sí está protegida: el código no se puede modificar y los datos no se pueden ejecutar.
- No se pueden instalar programas ni leer discos FAT16. Las notas se sacan con `tools/disk.py`.
- Ocho notas de 4 KiB, texto ASCII (sin tildes ni eñes) y teclado estadounidense.
- Lo escrito en el último medio segundo, si no has pulsado F2, se pierde en un corte.
- **Solo se ha probado en QEMU**, no en una placa. Necesita pantalla, teclado, ratón y disco VirtIO.

¿Es el más pequeño del mundo? No se afirma: hay demostraciones gráficas que caben en un sector de arranque, y no se ha hecho un estudio comparativo. Lo medido es lo de la tabla.

## Usarlo

Hacen falta Zig 0.15.2, Python 3 y `qemu-system-aarch64`.

    zig build run      # abre una ventana; guarda en dekeos.img
    zig build test     # 27 pruebas de extremo a extremo
    zig build count    # instrucciones por función (requiere cc y aarch64-linux-gnu-nm)

| Tecla | Qué hace |
|---|---|
| Tab | cambia de ventana |
| F2 | guarda ya |
| Flechas, Inicio, Fin, Supr | mueven el cursor; en Archivo, arriba y abajo cambian de nota |
| C | en la calculadora, borra |

Las ventanas se arrastran por el título.

    python3 tools/disk.py list dekeos.img
    python3 tools/disk.py get dekeos.img 1 > nota.txt
    python3 tools/disk.py put dekeos.img 1 < nota.txt    # con dekeOS apagado

dekeOS solo escribe en discos creados por `tools/disk.py`: cualquier otro lo deja intacto.

Licencia MIT, como NanoOS.
