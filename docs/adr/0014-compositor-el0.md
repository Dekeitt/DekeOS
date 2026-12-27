# ADR 0014 — Compositor EL0 y entrada VirtIO

**Estado:** experimental, verificado en [CI #63](https://github.com/Dekeitt/nano-os/actions/runs/52134404787).

- Un único compositor ELF EL0 con dos ventanas internas, modelo y dibujo
  en espacio de usuario. No incorporar un gestor gráfico al núcleo.
- Perfil independiente: conservar las rutas normales, de probes, shell,
  IPC y demostración gráfica.
- Tres syscalls experimentales, rectángulos por lotes y copia completa
  previa a validación; framebuffer/colas/MMIO sin acceso EL0. Un único
  contexto activo, sin ABI gráfica pública estable ni clientes externos.
- Reutilizar GPU 2D y raster. Dos eventq split de 32 entradas, una página
  DMA por dispositivo; detección por capacidades EV_BITS, no por orden
  fijo de slots. No LED/statusq, rueda, teclado completo ni multitouch.
- Sin IRQ virtio: WFI + tick al estar ocioso (latencia de sondeo hasta un
  tick nominal y tiempo de procesamiento); reducir latencia con IRQ
  de dispositivos en un paso posterior. No bare-metal físico.
- Reset confirmado antes de scrub y liberación DMA; si reset falla,
  detener sin reutilizar la memoria potencialmente activa.
- Alternativas descartadas: framebuffer compartido RW (acceso a toda la
  salida), doble buffer (75 páginas más), dibujar ventana individual en
  EL1 (política del escritorio en el kernel), integración multiproceso
  inmediata (aumenta la superficie de cambios).
