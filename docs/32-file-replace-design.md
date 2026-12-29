# Diseño 32 — Archivos de hasta 64 KiB, creación y reemplazo seguro

**Estado: aceptado.** Avance en el [hito 31](33-large-files.md). Decisión en
el [ADR 0032](adr/0032-file-replace.md). Parte de la
[medición 31](31-disk-measurement.md).

## Qué cambia para un programa

| | Hoy | Propuesta |
|---|---|---|
| Tamaño máximo | 4 KiB | 64 KiB |
| Escribir | Solo dentro de un archivo de un sector | Además, reemplazar el archivo entero |
| Crear | No | Sí, hasta 8 archivos por volumen |
| Leer | Un sector por petición | Hasta 7 sectores contiguos |
| Corte de corriente al guardar | Nota de un sector, vieja o nueva | Igual, con cualquier tamaño |

Sin syscalls nuevas. `open` ya define «crear» (4) y «truncar» (8), que el disco
RAM acepta y FAT rechaza. Abrir con escribir y truncar empieza un reemplazo, `write` añade
al final y **`close` lo confirma**. Si el programa termina sin cerrar, el archivo
anterior sigue intacto. Escribir sin truncar se comporta como hoy.

Cambia un detalle visible: `close` puede devolver error, y entonces no se guardó.

## Por qué reemplazar y no ampliar

Ampliar un archivo toca dos sitios, la cadena FAT y el tamaño en el directorio, en
sectores distintos. Un corte entre ambos deja un volumen que el propio NanoOS
rechazaría al montar. Al reemplazar, un único sector decide:

1. Escribir los datos en clústeres libres y su cadena en ambas FAT. **FLUSH.**
2. Escribir la entrada de directorio: primer clúster y tamaño a la vez. **FLUSH.**
   Hasta aquí vale el archivo viejo; después, el nuevo.
3. Liberar la cadena vieja en ambas FAT, sin FLUSH.

Un corte puede dejar clústeres marcados sin dueño. No dañan nada: NanoOS conoce
todos los archivos del volumen, porque rechaza los que no entiende, y los reutiliza.
Otro sistema los vería como espacio perdido, reparable con `fsck`.

El coste: dos FLUSH en vez de uno (unos 2,5 ms cada uno en QEMU) y espacio para las
dos versiones durante el guardado.

## Comprobación del protocolo

`tests/test_fat_replace_model.py` simula siete guardados seguidos y corta en todos
los puntos, con cualquier subconjunto de los sectores aún no confirmados: casi 700
estados en cada una de cuatro situaciones del directorio. Todos montan, contienen
versiones completas y conservan lo confirmado. Tres órdenes incorrectos fallan.

Es un modelo del diseño, no del código que se escriba. **Supone que un sector de
512 B se escribe entero o nada.** Si un dispositivo no lo garantiza, un corte puede
dañar el sector del directorio; evitarlo exigiría un diario, fuera de esta propuesta.

## Estructuras

- **Tramos en vez de cadenas.** Hasta ocho tramos (inicio, longitud) por archivo.
  Los ocho archivos siguen ocupando 448 B; con cadenas de 64 KiB serían 2.368 B.
  Todo volumen aceptado hoy sigue siéndolo: 8 clústeres son 8 tramos como mucho. Un
  archivo mayor con más de ocho fragmentos se rechaza, como hoy todo el que pasa de
  4 KiB.
- **Clústeres compartidos:** se comparan tramos, no clústeres. Con 8×64 KiB, un
  máximo de 2.016 comparaciones en lugar de más de medio millón.
- **Reserva:** el hueco más grande (al implementarlo se descartó el primero, que
  podía agotar los ocho tramos). Respeta
  los clústeres marcados como defectuosos. Sin sitio o con más de ocho tramos:
  `-28`, y el archivo anterior intacto.
- **Lectura:** los 7 sectores que caben en la página DMA actual hacen de caché.
- **Un reemplazo a la vez** en todo el volumen. Falla con `-11` si el archivo está
  abierto en otro sitio, y nadie puede abrirlo mientras dure.

RAM dinámica: igual. Código: al `.text` persistente le quedan 128 B en su última
página, así que crecerá al menos una (4 KiB).

## Permisos

Como ahora: solo el editor escribe, el explorador lee y los demás no acceden. Se
siguen rechazando el medio o archivo de solo lectura, nombres fuera de 8.3 y un
noveno archivo. El editor comprueba hoy que crear devuelve `-13`; esa autoprueba
cambiaría a propósito.

## Plan, en entregas separadas

1. **Leer.** Tramos, 64 KiB y lectura agrupada. No escribe nada nuevo.
2. **Reemplazar y crear** en el módulo FAT, con el mismo barrido de cortes sobre el
   código real en el host, fallos de escritura y de FLUSH inyectados, y comparación
   de la imagen completa en QEMU.
3. **Usarlo.** Sin este paso no se nota: el editor maneja 16 caracteres.

## Fuera de alcance

Borrar (requiere una syscall nueva), renombrar, carpetas, nombres largos, añadir al
final sin reescribir y más de ocho archivos.

## Qué hay que decidir

1. **Confirmar al cerrar.** Es lo que da el todo o nada; a cambio, lo escrito y no
   cerrado se pierde.
2. **64 KiB.** Más es posible, pero cada guardado reescribe el archivo entero.
3. **Quién lo usa.** Propuesta: que el editor pase de una línea de 16 caracteres a
   un texto de varias líneas con desplazamiento, limitado a 4 KiB.
