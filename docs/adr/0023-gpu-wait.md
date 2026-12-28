# ADR 0023 — Plazo de GPU y backend IRQ opcional

Estado: aceptado tras [CI #129](https://github.com/Dekeitt/nano-os/actions/runs/52254179756) y [CI #130](https://github.com/Dekeitt/nano-os/actions/runs/52300076698). IRQ por defecto solo en persistente.

- Mantener GPU 2D síncrona, una petición, dos descriptores, fence y
  framebuffer único, sin nueva ABI ni DMA; no añadir un gestor de I/O
  asíncrono ni hilos.
- En el perfil persistente, acotar sondeo por 3 s de CNTPCT; la opción
  IRQ usa el comparador absoluto de H21, únicamente durante la espera.
- Factorizar ruta SPI/ACK y contadores en `virtio_irq.zig`, con una
  instancia independiente por transporte. La IRQ no determina éxito;
  validar la respuesta completa incluso si IRQ llega tarde o vacía.
- Marcar transporte no listo tras error post-publicación; conservar
  DMA hasta reset confirmado; prueba aislada de transferencia sin
  notificar, IRQ vacía software, plazo físico y recuperación.
- Comparar con el mismo daño preciso y secuencia de comandos. Decidir
  default por datos, no por presunta superioridad de IRQ sobre sondeo
  para operaciones muy breves. [Método y límites](../22-gpu-wait.md).

CI #129: A→B 24.323.114→1.113 consultas y 146,395→51,501 ms de suma
invitada; P95 1810→176 µs, mediana 55→74 µs, 104 páginas dinámicas
intactas. Se prioriza la reducción de esperas largas, se mantiene A
como opción y se propone B por defecto tras nueva CI con GPU y Block
IRQ simultáneos. Sin afirmar una mejora proporcional de FPS o energía.

CI #130 confirma P95 1763→277 µs y suma 176,017→79,825 ms,
mediana 78→129 µs; regresiones completas con ambos IRQ. Small normal
añade una página estática, 104 dinámicas intactas. Mantener el modo A
y no equiparar resultados de comando con FPS físicos.
