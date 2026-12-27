# ADR-010 — VFS temporal con capacidad acotada

## Estado
Aceptada experimentalmente. No es ABI congelada ni almacenamiento persistente.

## Decisión
- VFS en RAM de raíz plana: 4 nodos, máximo 512 B por archivo y 31 bytes de nombre ASCII, ruta absoluta de 32 bytes máximo. Una raíz implícita, ficheros regulares únicamente. `/welcome.txt` de solo lectura inicial; no hay directorios anidados, unlink, seek, renombrado, enlaces ni permisos multiusuario.
- Un único almacén estático. No usa PMM, heap, bloques físicos ni controladores de disco. Se inicializa una vez en el probe; los contenidos duran hasta el reinicio, también tras exit/fallo del dueño. La memoria está acotada por `@sizeOf(Store)`, que se registra en CI. Almacenamiento interno simple con huecos no permitidos. La imagen normal aún no ejecuta aplicaciones y no incorpora el RAM disk de prueba.
- Tabla de cuatro descriptores por proceso (3..6; 0 y 2 reservados, 1 stdout), posición y acceso por handle, cierre automático en el reaper tras toda terminación. Cierre no borra el fichero; la capacidad se libera solo al reiniciar, no hay unlink. Open valida tabla y nodo antes de crear/truncar. Escribir más que la capacidad devuelve ENOSPC sin prefijo.
- ABI experimental v1 compatible: open=3, close=4, read=5, write=1 ampliado a FD de archivo. Opt-in solo para dueño ELF, el probe estático conserva el despacho antiguo. Máximo I/O 256 B; flags de open 1 lectura, 2 escritura, 4 crear, 8 truncar (crear/truncar exige escritura).
- read: peek sin mover cursor, validar cada hoja RW y AT S1E0W para toda la longitud pedida cuando haya datos, copiar solo los bytes disponibles, luego commit. EOF o cero longitud no toca el puntero. write/open validan toda la fuente antes de mutar. Todo serializado con IRQ enmascaradas; sin reentrada ni asignaciones.

## Consecuencias
Capacidad deliberadamente reducida, sin persistencia ni API POSIX completa. El siguiente hito añadirá shell/listado y ejecución desde archivos cuando exista soporte de imágenes mayores. Las aplicaciones actuales siguen cargándose como ELF embebido separado; no se ejecuta todavía un ELF desde el VFS. Sin concurrencia entre procesos ni protección multiusuario.
