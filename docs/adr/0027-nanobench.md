# ADR 0027 — NanoBench: suite de rendimiento separada del kernel

Estado: aceptado. Uso y método en [benchmarks/README.md](../../benchmarks/README.md).

Contexto: cada hito de rendimiento añadía su propio A/B, sin comparar
revisiones entre sí ni con otros sistemas.

Decisión:

- Todo vive en `benchmarks/`. La instrumentación se aplica a una copia
  desechable del repositorio (`git archive`), nunca al código que se entrega.
- Los contadores deterministas (sectores, bytes, RAM) bloquean la CI si
  empeoran; los tiempos solo avisan cuando mediana y p95 suben más del 25 %.
- La referencia es el último artefacto válido de `main`. La primera
  ejecución tras integrar no tiene referencia: es un arranque, no un aprobado.
- Los sistemas externos se fijan por revisión o SHA-256 y no se redistribuyen.
- En producción solo cambia la recepción IPC: una validación completa en
  vez de dos cuando hay mensaje; con la cola vacía se sigue validando.

Consecuencias:

- Los parches de instrumentación buscan texto exacto y fallan de forma
  explícita si cambia el código que tocan; hay que actualizarlos con él.
- `calibration/compute-reference.json` reproduce commits concretos de la
  rama original. Se integra con merge commit: un squash los dejaría fuera
  de la historia y rompería ese workflow.
- `nanobench-ia32` está en rojo: el servidor de KolibriOS ya no ofrece la
  nightly fijada (HTTP 404). La referencia IA-32 propia pasa. No se oculta ni
  se cambia de versión; se resuelve con la variable `KOLIBRI_IMAGE_MIRROR`
  apuntando a una copia autorizada de la misma imagen.
- Tiempos TCG: no son hardware, WCET ni una clasificación entre
  arquitecturas. MenuetOS y ARM64 físico siguen sin medirse.
