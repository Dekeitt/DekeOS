# ADR-011 — Shell EL0 opcional y ejecución secuencial

## Estado
Aceptada experimentalmente; verificada en [CI #49](https://github.com/Dekeitt/nano-os/actions/runs/52129172128).

## Decisión
- Perfil operativo separado `nano-shell.elf`, no convertir los probes en servicios del sistema ni ampliar el perfil mínimo por defecto.
- Shell y demo se compilan como ELF estáticos independientes, embebidos como bytes RO de kernel. Reutilizar cargador ELF, validación W^X, syscall SVC, VFS y reaper existentes.
- El rol de proceso, establecido exclusivamente en EL1, permite a shell leer stdin (0), enumerar raíz (syscall 6) y solicitar exec (7). Demo conserva la ABI anterior. No aceptar punteros a código ni rutas a ejecutables arbitrarios. Catálogo inmutable de una entrada "demo", separado del directorio VFS.
- UART RX por sondeo no bloqueante, acotado y precedido de validación completa de destino. El cliente reintenta EAGAIN; falta bloqueo por evento, no atribuir eficiencia de CPU en espera.
- Exec es una acción de terminación, no fork ni un salto ELF directo: reaper despublica y limpia la rama shell; después carga demo, ejecuta, libera y crea una shell nueva. El VFS perdura. Salida de shell devuelve EL1 a idle.
- Editor ASCII de 96 bytes, rechaza línea entera si desborda, parser estricto. Sin heap, historial, pipes, señales ni API POSIX completa.

## Consecuencias
Pocas operaciones nuevas y un solo dueño de memoria; interacción real en espacio de usuario. A cambio se pierde estado de shell al ejecutar programa y el sondeo consume CPU. No hay procesos concurrentes ni IPC. Las pruebas deben observar los marcos recuperados, FD cerrados y fallos de capacidad, no solo el texto de demo.
