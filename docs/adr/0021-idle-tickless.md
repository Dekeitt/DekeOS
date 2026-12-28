# ADR 0021 — Reposo sin tick periódico del escritorio IRQ

Estado: propuesto/implementado en rama H20, pendiente de CI.

- Preservar el quantum periódico con trabajo listo; solo desarmar CNTP
  después de drenar ambas colas y constatar que todas las ramas están
  bloqueadas. IRQ enmascaradas desde última lectura hasta WFI, limpiar
  exclusivamente PPI de reloj, no perder entrada; rearmar antes de EL0.
- Separar contador IRQ de reloj monotónico de 100 ms (CNTPCT). info(1)
  conserva unidades/ABI; perfiles anteriores conservan semántica.
- Al retirar sesión, validar plazo de un quantum mediante IRQ one-shot,
  no dejar temporizador periódico en kernel inactivo. No temporizadores
  por tarea ni cambios en VirtIO Block.
- Opción `idle-tickless` verdadera por defecto solo con entrada IRQ,
  desactivada para sondeo. Instrumentación opcional A/B y comprobación
  de preempción real, exactitud de píxeles, guardado y memoria.
- Resultados, mecanismo y límites en [H20](../20-idle-tickless.md).
