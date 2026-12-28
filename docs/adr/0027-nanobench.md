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
- KolibriOS comprime sus builds antiguas en el mismo sitio: la imagen
  fijada daba 404 como `.img` y sigue publicada como `.img.zst`. Se prueban
  ambos nombres y el SHA-256 fijado se comprueba sobre la imagen
  descomprimida, sin cambiar de versión. Si algún día la retiran, queda
  `KOLIBRI_IMAGE_MIRROR`; una imagen ausente o distinta sigue fallando.
- Tiempos TCG: no son hardware, WCET ni una clasificación entre
  arquitecturas. MenuetOS y ARM64 físico siguen sin medirse.
