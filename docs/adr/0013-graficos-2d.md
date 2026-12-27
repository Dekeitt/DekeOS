# ADR-013 — Rasterizador puro y backend VirtIO GPU 2D

## Estado
Experimental; verificado en [CI #58](https://github.com/Dekeitt/nano-os/actions/runs/52132369069).

## Decisión
- XRGB8888, superficie acotada con stride validado, operaciones de dibujo originales y clipping, Bresenham y copia solapada. Dirty bounding rectangle sin asignaciones. Resolución inicial 320×240, 300 KiB, una sola superficie, sin doble buffer.
- Transporte separado de rasterización: QEMU virt-8.2 moderno MMIO GPU 2D, cola split 0 de dos descriptores, solo VERSION_1, una petición en vuelo y fence, sondeo acotado, DMA identidad coherente de QEMU. Una página de cola, tramo framebuffer de 75 páginas. No IRQ GPU ni GPU físico, PCI, IOMMU, cursor o aceleración 3D; mapear bus MMIO únicamente en perfil gráfico.
- Validar todo resultado, actualizar solo dirty, desactivar scanout/detach/unref/reset antes de scrub/free, no liberar memoria potencialmente activa si reset falla. MMIO y backing EL1, no se concede acceso gráfico EL0 todavía.
- Perfil gráfico separado del mínimo, shell e IPC. Escena no es GUI final, será cliente de pruebas. QMP screendump compara RGB completo antes y después frente a oráculo host; sin afirmar FPS.
