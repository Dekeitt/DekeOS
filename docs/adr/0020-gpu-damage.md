# ADR 0020 — Daño gráfico preciso con capacidad fija

Estado: implementado en rama H19, pendiente de CI.

- Invalidar solo glifos visibles cambiados y cabeceras, conservar panel
  completo en recuperación de cliente; evitar repintado saturado.
- Daño acotado a dos regiones disjuntas, fusionar por área extra ≤256 px,
  con reducción segura a una región si hay solape. No heap, sin framebuffer
  duplicado, mismo ABI. El kernel calcula daño a partir de comandos válidos,
  no confía en regiones declaradas por EL0.
- Transferir regiones antes de un único flush de bounds. Aceptar un comando
  adicional si resulta útil para reducir bytes; medir por separado área
  flush, comandos, bytes y latencia. Mantener sondeo GPU actual.
- Perfil persistente B por defecto, A seleccionable para benchmark, RAM y
  perfiles históricos conservan comportamiento. Mediciones optativas con
  contador físico e instrumentación QMP; oráculo completo y regresiones.
