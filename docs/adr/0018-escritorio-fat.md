# ADR 0018 — Integración gráfica FAT16 sin nueva ABI

Estado: aceptado y verificado en [CI #79](https://github.com/Dekeitt/nano-os/actions/runs/52169265289).

- Perfil opt-in gráfico con disco, conservar los perfiles RAM y serie.
- Reutilizar coordinador, IPC, VFS y FAT16 cacheado; no introducir
  syscalls para tipos de dispositivo. El editor usa formato fijo
  ASCII 16 B con padding de espacios; no crear/extender/truncar.
- SVC de archivo permitida devuelve al coordinador con frame y rama
  activa, realiza I/O de forma síncrona con IRQ enmascaradas, valida
  punteros y reanuda. No se duerme con un puntero de usuario pendiente.
- Tabla FD independiente por dueño; explorador RO; sin acceso de GPU,
  calculadora o compositor al disco. Liberar tablas y DMA solo con
  proceso retirado y dispositivo reseteado. Rechazar montaje corrupto.
- H17b no cambia interrupciones, scheduler ni plataforma. Probar 8 MiB
  y comparar imagen completa del host. No acceso a discos físicos.
