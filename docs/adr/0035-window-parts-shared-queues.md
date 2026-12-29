# ADR 0035 — Ventanas por partes y una página de colas

Estado: **aceptado**. Medidas en el [hito 34](../36-bigger-editor.md).

## Contexto

El editor enseñaba 40 caracteres porque la ventana entera viajaba en un mensaje de 64
bytes. Además, con 256 KiB de RAM no sobraba ni una página.

## Decisión

1. **Ventanas por partes.** Un mensaje sigue midiendo 64 bytes: posición del cursor,
   número de parte, si hay más y 60 celdas. El cliente envía solo las partes que
   cambian. El compositor pide la siguiente con el código de tecla 0. Si un teclado
   lo enviara, el compositor lo descarta. Calculadora y explorador caben en una parte.
2. **El compositor sigue sin fiarse.** Las partes deben llegar en orden creciente, así
   que un cliente no puede retenerlo con mensajes sin fin: en el editor son seis como
   mucho. Una parte repetida, fuera de la ventana o con caracteres no imprimibles
   cierra ese cliente.
3. **Otra distribución.** El editor ocupa la columna izquierda; calculadora y
   explorador, la derecha.
4. **Una página para las colas de GPU, teclado y ratón**, cada una en su tramo. Como
   es de los tres, no vuelve al asignador hasta que los tres confirman su reset. Si uno
   no responde se conserva todo, también el búfer de pantalla.
5. **Pila de arranque de 12 KiB** en las imágenes optimizadas.

## Qué cambia en la protección

- Entre programas, nada. El límite de mensaje del kernel no cambia.
- Entre dispositivos, tampoco: sin IOMMU, cualquiera podía ya escribir en toda la RAM.
- El disco conserva su página: su caché de lectura la llena.

## Alternativas descartadas

- **Mensajes de 400 bytes**: los seis buzones crecerían 2 KiB para todos los perfiles.
- **Memoria compartida entre editor y compositor**: evita copias, pero abre una vía
  nueva entre programas que hoy no existe.
- **Pila de 8 KiB**: ahorra otros 4, pero el peor caso calculado es de 8,5.
