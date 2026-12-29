# ADR 0032 — Reemplazo de archivos por copia con el directorio como confirmación

Estado: **aceptado**. Avance en el [hito 31](../33-large-files.md).

## Contexto

FAT16 solo admite escribir dentro de un archivo ya asignado de un sector
([ADR 0016](0016-fat16-acotado.md)). Ampliarlo exige cambiar metadatos, y FAT no
tiene diario.

## Decisión

1. **Reemplazar el archivo entero** en clústeres libres y publicarlo con la entrada
   de directorio, que cabe en un sector. Dos FLUSH: antes y después de publicar.
2. **Reutilizar `open`/`write`/`close`** con los bits «crear» y «truncar»; `close` confirma.
3. **Guardar tramos**, máximo ocho por archivo, y 64 KiB por archivo.
4. **No recuperar al montar.** Los restos de un corte no tienen dueño y se reutilizan.

## Alternativas descartadas

- **Ampliar en el sitio**: dos sectores sin orden que deje siempre un volumen válido.
- **Diario propio**: más código y escrituras; además, otros sistemas lo ignorarían.
- **Archivo temporal y renombrar**: necesita dos entradas y una syscall más.
- **Confirmar en cada `write`**: reescribiría el archivo por cada 256 B.

## Consecuencias

- Hace falta espacio libre para la versión nueva completa.
- Un guardado cuesta un FLUSH más que hoy.
- Se apoya en que el dispositivo escriba cada sector de forma indivisible.
- Leer y escribir a la vez el mismo archivo desde dos programas no está permitido.
