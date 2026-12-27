# ADR 0017 — Reducir operaciones de I/O con ventanas FAT

Estado: aceptado y verificado en [CI #77](https://github.com/Dekeitt/nano-os/actions/runs/52162452300).

- Conservar una pareja de sectores de metadata por montaje y comparar
  cada entrada usada; se mantiene la detección de espejo inconsistente,
  ciclos y propiedad. Sin caché global de FAT.
- Un tag permite reutilizar el buffer VFS existente mientras el mismo
  volumen sea de dueño exclusivo. Invalidar al remontar, antes de RMW
  y ante lecturas fallidas. Sin diferir escrituras; no cambiar FLUSH.
- A/B con variantes compiladas del mismo código. Contar I/O y medir
  CNTPCT por lotes, sin impresión durante la medida. No confundir
  resultados QEMU con tiempo de hardware físico.
- Priorizar consolidación gráfica con FAT16 después de medir y validar.
