# ADR 0016 — FAT16 acotado y VirtIO Block

**Estado:** aceptado para el perfil experimental; verificado en [CI #74](https://github.com/Dekeitt/nano-os/actions/runs/52158909553).

- Perfil de almacenamiento independiente y ELF shell. MMIO del bus
  mapeado solo EL1 cuando hay GPU o almacenamiento; no cambiar el
  hardware objetivo (virt-8.2). Una página DMA para cola, cabecera,
  sector y status, una petición en vuelo.
- Reutilizar ABI VFS y copiador EL0; operación de disco en coordinador
  fuera de excepción. Backend FAT16 y tabla FD privados; no acoplar
  FAT al RAM disk de apps/shell ni introducir una capa POSIX.
- FAT16 validado por BPB + capacidad + cadenas completas de todos los
  archivos soportados. Espejos de FAT comparados para esas entradas,
  rechazar ciclos y clúster compartido. Sin particiones/subdirectorios/
  LFN/asignación dinámica de clústeres.
- Escritura acotada a un clúster preasignado y tamaño fijo, read-modify-
  write + FLUSH obligatorio. No metadatos modificados, no journal ni
  promesa de atomicidad ante corte de energía. Respetar RO del medio y
  archivo. No usar simultáneamente el mismo volumen fuera de NanoOS.
- QEMU solo con archivos desechables recién generados; verificar
  persistencia mediante dos arranques y comparación completa del host,
  además de RO y corrupción. Sin acceso a dispositivos físicos.
- Futuras revisiones: creación y extensión de archivos con protocolo
  de actualización de metadatos, integración de VFS de aplicaciones,
  IRQ de disco/entrada, medidas y hardware real según placa acordada.
