# ADR 0024 — Reutilizar el prefijo DTB sin desreservar firmware

Estado: aceptado, [CI #138](https://github.com/Dekeitt/nano-os/actions/runs/52309748318).

El saneado al arrancar lo retira el [ADR 0033](0033-strip-rendering.md).

Contexto: DTB de QEMU virt directo vive solo durante arranque. Reservar
todo el MiB consume RAM utilizable. En otros boot paths pueden existir
consumidores, initrd o reservas que impiden reutilizarlo.

Decisión: reservar la guarda de 4 KiB, kernel y todas las reservas reales
antes de sanear los marcos candidatos; no añadir otro asignador, bitmap,
heap, copia del blob o API de desreserva. Eliminar punteros al DTB por
diseño (solo copiar enteros). Aplicar a todos los perfiles del arranque
directo, con opción de referencia `-Dreclaim-boot=false`; por defecto tras CI. Verificar RW/NX y rechazo EL0 con las mismas tablas
MMU. Mantener el contrato de placa emulada y excluir initrd.

Consecuencias: hasta 1020 KiB brutos recuperables, coste de sanear una
vez y crear hasta 255 descriptores de hoja en la misma tabla L3. El
beneficio real depende de los marcos estáticos y tablas. No implica
reducción de latencia física ni permisos nuevos para código de usuario.

Alternativas: mover ELF (rompe un contrato innecesariamente), copiar DTB
(retiene RAM), o liberar reservas de firmware dinámicamente (inseguro).
El modo de referencia queda para reproducir medidas.

Resultado: 255 páginas (1020 KiB) netas en todos los pares A/B, sin
crecimiento de páginas estáticas, tablas o dinámica persistente.
Saneado Small 7,375 ms (mediana); Debug 0,484 ms. Host primer frame Small
144,612→151,866 ms, coste de una vez. No se afirma que boot sea más rápido.
Mantener B por defecto por ahorro de RAM. H24 revisará coste de limpieza
y recorrido de MMU; no introducir asm ni omitir limpieza sin medir.
