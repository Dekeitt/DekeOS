# ADR 0020 — Daño gráfico preciso con capacidad fija

Estado: aceptado tras [CI #87](https://github.com/Dekeitt/nano-os/actions/runs/52175268197).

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

Resultado: -86,69 % bytes y -84,94 % píxeles escritos en la secuencia
A/B, +14 comandos GPU por sesión, 104 páginas dinámicas intactas.
Mayor coste inicial/cercano y una página estática adicional Debug normal.
[Resultados y límites](../19-gpu-damage.md).
