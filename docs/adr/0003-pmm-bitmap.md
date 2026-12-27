# ADR-003 — Bitmap de marcos físicos y DTB

Estado: aceptada para el perfil QEMU inicial.

## Contexto

Antes de activar traducción virtual hacen falta marcos libres para las tablas de páginas. No existe heap y se persigue un kernel pequeño; reservar memoria como libre por error puede corromper código, pila o datos de firmware.

## Decisión

- Páginas de 4 KiB y dos mapas de bits (ocupada, reservada), con pista de búsqueda por palabra u64.
- Regiones RAM desde DTB, no un tamaño de RAM fijo. Reservar memreserve, /reserved-memory estático y el prefijo DTB/kernel hasta el final de pila. MMIO queda fuera de las regiones RAM.
- Capacidad de 64 MiB de RAM administrada (4096 bytes de mapas estáticos), 16 regiones RAM y 32 reservas incluyendo la propia. Rechazar exceso sin truncar silenciosamente.
- PMM no concurrente; inicializar antes de habilitar interrupciones. No exponer todavía a aplicaciones.

## Alternativas

- Lista de marcos libres: fácil de retirar uno, pero más metadatos o escrituras en todos los marcos al arrancar.
- Buddy allocator: útil para bloques grandes, coste y complejidad prematuros.
- Un solo bitmap: más compacto, pero requeriría consultar aparte el estado de las regiones reservadas al liberar.
- Hardcodear RAM: menos código, pero impide variar la memoria de QEMU con seguridad.

## Consecuencias

El recorrido de palabras puede crecer con la ocupación. No hay asignaciones contiguas ni liberación de reservas de arranque todavía. La capacidad explícita permite verificar tamaños y evitar un heap circular. Se revisará al portar a una placa real y antes de ampliar RAM. No se afirma una latencia medida.
