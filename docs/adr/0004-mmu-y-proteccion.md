# ADR-004 — Traducción EL1 de 4 KiB, W^X y bloques L2

Estado: decisión para QEMU virt, un único CPU.

## Contexto

Preparamos la memoria virtual y aislamiento futuro tras validar el PMM. No se requiere todavía un espacio de direcciones por proceso, un mapa alto ni una biblioteca de tablas genéricas.

## Decisión

- TTBR0, VA 39 bits, PA 32 bits, gránulo de 4 KiB; TTBR1 deshabilitado. Tres niveles y bloques L2 de 2 MiB para RAM contigua con política uniforme.
- Separar páginas de código R-X, rodata R-- y datos RW- con permisos EL1, PXN/UXN y WXN. Device-nGnRnE para UART y GIC, Normal WB/WA para RAM.
- Excluir todas las reservas físicas externas y el DTB/hueco de arranque; mapear explícitamente solo kernel y RAM no reservada, con comprobación de colisiones.
- Tablas obtenidas dinámicamente del PMM y constructor offline con 96 marcos máximos contabilizados. No modificar una tabla viva; cambiarla requerirá política de break-before-make y TLBI.
- Activar cachés y traducción en el reset verificado de QEMU, con barreras y lectura de registros.
- Probar traducción no identidad y dos Data Abort de escritura protegida. Recuperación exclusiva del PC y FAR deliberados.
- Separar ejecutable normal de ELF de pruebas: no hacer autopruebas exhaustivas en cada arranque.

## Alternativas

- L3 para toda RAM: sencillo, pero 16/32 tablas L3 adicionales para 32/64 MiB, en lugar de un bloque por 2 MiB uniforme.
- Un gran bloque RWX: menos tablas, pero no protege secciones ni distingue MMIO.
- Mapa de kernel de direcciones altas: útil junto con EL0, innecesario para este hito.
- Gestor virtual dinámico: requiere liberación, invalidación y reglas de concurrencia; posponer hasta necesidad.

## Consecuencias

No hay EL0 efectivo, ASID, SMP, paginación bajo demanda, swap ni mapeo/unmapeo dinámicos. El alias de prueba conserva un marco mientras está mapeado; no se crea en el ELF normal. El DTB queda físicamente reservado hasta implementar su ciclo de vida. No se afirma que la protección de escritura en EL1 constituya aislamiento entre procesos.
