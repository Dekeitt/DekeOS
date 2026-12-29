# ADR 0033 — Pintar por franjas, limpiar al entregar y callar por defecto

Estado: **aceptado**. Medidas en el [hito 32](../34-light-kernel.md).

## Contexto

El escritorio de aplicaciones guardaba en RAM la pantalla entera: 75 de sus 139
páginas. El arranque borraba 1 MiB que casi nadie usa y escribía unos 3,5 KB de
diagnóstico por la serie.

## Decisión

1. **Guardar órdenes, no píxeles.** Los lotes de `draw` se acumulan en una lista de
   128 huecos. `present` pinta cada región en un búfer de 24 filas y lo copia a la
   GPU antes de la siguiente franja. La ABI no cambia.
2. **Una región se abre con un rectángulo que la cubre.** Todo píxel enviado se ha
   escrito en ese fotograma. Como mucho dos regiones y cuatro pantallas de píxeles;
   lo que no cumple se rechaza con `-22`, y la lista llena con `-28`.
3. **Limpiar al entregar, no al arrancar.** Las páginas de EL0, las tablas y la
   memoria de dispositivos ya se ponían a cero al asignarlas. El hueco del DTB se
   libera sin borrar, como el resto de la RAM. Sustituye esa parte del
   [ADR 0024](0024-boot-memory.md). En Debug y en las autopruebas se ensucia con
   `0xa5`, para que falle quien confíe en recibir ceros.
4. **Los escritorios callan salvo con `-append log`.** Siempre salen el saludo, lo
   que escriben los programas y los errores. En las demás imágenes la serie es la
   interfaz y no cambia. `log` sustituye a `frame-log`.

## Alternativas descartadas

- **Que el compositor pinte cada franja**: multiplica sus instrucciones y sus syscalls.
- **Franjas de 16 filas**: tres páginas menos, pero cambiar de ventana (22 filas)
  necesitaría el doble de transferencias.
- **Borrar la franja antes de pintar**: trabajo que la regla de la región evita.
- **Limpiar bajo demanda en el asignador**: repetiría lo que ya hace quien entrega.

## Consecuencias

- La imagen completa solo existe en el dispositivo. Una pantalla que lea
  directamente de la RAM, como en muchas placas, necesitaría el búfer completo.
- VirtIO permite indicar el desplazamiento dentro de la memoria adjunta, pero no
  habla de adjuntar menos que el recurso. QEMU 8.2.2 lo admite; está comprobado solo ahí.
- La primera pantalla usa 11 comandos de GPU en vez de 2.
- Toda página nueva visible para EL0 o un dispositivo debe limpiarse al asignarla.
