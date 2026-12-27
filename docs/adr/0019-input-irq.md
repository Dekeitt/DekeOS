# ADR 0019 — IRQ de entrada, entrega diferida y WFI

Estado: aceptado, verificado en CI #84.

- Conservar reloj periódico y perfiles previos; en el escritorio FAT16
  seleccionar IRQ por defecto, sondeo de referencia por opción de build.
- Validar rutas SPI de DTB antes de MMU (DTB después no mapeado). Mantener
  mapa concreto QEMU virt-8.2 con GICv2 y un CPU. No ampliar privilegios EL0.
- El vector de input solo ACK y contadores; EOI completo. Separar consumo
  de anillo, IPC, GPU y disco del manejador. IRQ EL0 no fuerza un cambio de
  tarea, no toca ramas de memoria. Retirar SPI antes del reset/DMA libre.
- Con IRQ enmascaradas, vaciar colas (incluido descarte de SYN de teclado)
  y WFI sin ventana vulnerable de pérdida de despertar. Habilitar IRQ para
  entregar pendientes, enmascarar antes de releer anillos. En B los ticks
  del reloj no disparan consultas vacías; A usa mismos filtros y reloj.
- Instrumentación optativa de host/invitado, no deducir latencia de conteos
  ni consumo de energía del número de sondeos; prueba de píxeles exacta y
  comparación completa del disco desechable.

Resultados completos: [H18](../18-input-irq.md). Se mantiene el plazo
acotado por contador físico de VirtIO Block (3 s) ante error de transporte,
sin abandonar fail-stop ni ampliar ABI.
