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
- Revisión 2, muestras: con 5 arranques el p95 era el máximo, y un pico del
  anfitrión decidía. Syscalls pasa a 20 arranques y cómputo a 24 rondas. El
  tamaño forma parte de la plataforma: no se comparan campañas distintas y la
  primera ejecución posterior no tiene referencia.
- Revisión 2, calibración: más arranques no bastan, porque entre el 4 y el 10 %
  sufre un pico. En TCG el p95 solo rechaza si lo superan los dos commits
  reservados; p99 y máximo solo avisan. Los límites no cambian y todo exceso
  queda en el candidato. Datos en
  [policies/README.md](../../benchmarks/policies/README.md).
- Revisión 2, CI: los workflows que corren en todas las ramas usan solo
  `push`. Con `pull_request`, cada commit de un PR se ejecutaba dos veces. A
  cambio ya no se prueba la mezcla con `main` antes de fusionar, sino en el
  `push` posterior, y un PR desde un fork no tendría esas comprobaciones.
- Revisión 2, descargas: `.github/actions/setup-tools` guarda los `.deb` y Zig.
  La clave incluye la versión exacta de la imagen del runner; si la caché
  falla, se usa la red. El SHA-256 de Zig se comprueba siempre; los `.deb` de
  la caché ya no pasan por la firma de apt, solo al descargarlos.
- Tiempos TCG: no son hardware, WCET ni una clasificación entre
  arquitecturas. MenuetOS y ARM64 físico siguen sin medirse.
