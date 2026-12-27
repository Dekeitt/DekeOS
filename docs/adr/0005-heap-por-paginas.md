# ADR-005 — Heap de objetos dentro de marcos PMM

Estado: decisión para un único CPU, kernel EL1 sin scheduler.

## Contexto

El PMM y MMU ya proporcionan marcos de 4096 B por identidad RW/NX. Necesitamos objetos variables pequeños, evitando memoria inicial reservada y dependencias de libc. Todavía no podemos ensamblar virtualmente marcos no contiguos para objetos grandes.

## Decisión

- Heap perezoso de páginas independientes, first-fit con quantum de 16 B.
- Cabecera intrusiva de 80 B con dos mapas de 256 bits (ocupación e inicio), enlace al siguiente marco y contador de objetos. Estado de control por instancia de cuatro palabras (32 B). No hay cabecera por objeto.
- Máximo 4016 B con alineación mínima 16 B; potencias de dos solicitadas entre 1 y 2048 B; solicitudes no realizables son errores explícitos.
- Devolver inmediatamente cada página sin objetos. La propiedad se comprueba recorriendo la lista propia antes de tocar metadatos; el comienzo de objeto se comprueba con bitmap. Si el proveedor no puede liberar el marco, el estado no se modifica.
- Verificar mapeo identidad RW/NX de cada marco real usando hoja MMU y AT/PAR; sin modificar tablas activas.
- API propia de alloc/free, sin concurrencia, uso desde hilo del kernel y no IRQ. La adaptación std.mem.Allocator, multi-página, redimensionamiento y limpieza para EL0 quedan para cuando haya un caso real.
- Mantener la separación entre ELF normal perezoso y ELF de pruebas.

## Alternativas

- Arena bump: muy barata pero no recupera huecos de objetos individuales.
- Slab con tamaños fijos: asignación barata, pero requiere clases, páginas por clase y puede desperdiciar espacio si hay tamaños variados.
- Lista de bloques con encabezado por objeto: flexible, pero más metadatos y reglas de división/coalescencia.
- TLSF o buddy: útiles a mayor escala o con necesidades de tiempo real, complejidad prematura.
- Objetos grandes sobre marcos consecutivos: incompatible con asumir que el PMM entrega continuidad física; requiere otra política.

## Consecuencias

La búsqueda no tiene latencia constante, y objetos de más de una página efectiva no están soportados. Los bytes devueltos no están inicializados. No se puede detectar un puntero obsoleto si coincide con una asignación nueva en la misma dirección. Se validan direcciones ajenas y estados simples, no se ofrece defensa contra corrupción arbitraria de memoria de kernel. Antes de introducir concurrencia o EL0 habrá que revisar sincronización, vida de objetos y limpieza.
