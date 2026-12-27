# Hito 12 — IPC, dos contextos EL0 y memoria compartida

## Objetivo y estado
Implementación inicial en perfil separado `nano-ipc.elf`, pendiente de CI. No se convierte la prueba en servicio permanente ni se cambia el arranque interactivo del hito 11. `zig build ipc-image` instala la imagen; `zig build test` construye y ejecuta la prueba en QEMU. No hay Zig ni QEMU locales; 32 pruebas Python anteriores aprobadas.

## Contextos y planificación

Dos instancias de un único ELF estático de pruebas, cada una con código, rodata, .data, pila y dos páginas de tablas privadas. Los punteros virtuales coinciden, las PA privadas no. La raíz TTBR0 permanece fija; solo L1[3] cambia. Se sella W^X antes de publicar, se retira la rama (invalidar + DSB/TLBI/ISB) antes de activar la siguiente. Sin ASID, SMP, prioridades ni asignación dentro de IRQ. El cambio usa el frame completo de 816 bytes y SP_EL0 guardado; el puente copia el frame a la pila real EL1 y reutiliza el restaurador de vectores. La identidad PA de cada contexto es inaccesible desde EL0.

```text
             EL1 coordinador (round robin)
     IRQ/SVC -> guardar Frame + SP_EL0
                 despublicar rama A
                 publicar rama B / TLBI
                 resolver receive pendiente
                 copiar frame / ERET
                          |
              +-----------+-----------+
              |                       |
         A (EL0, ID 1)           B (EL0, ID 2)
         PA privadas             PA privadas
              |                       |
         inbox A (2)             inbox B (2)
              +----- marco compartido -----+
                     A RW/NX | B R/NX
```

Estados: ready -> running -> ready (IRQ); running -> blocked (receive vacío), blocked -> ready cuando llega mensaje o cierra peer; running -> stopped (exit/fault) -> retired tras reaper. El handler no cambia mapas, no libera páginas ni hace I/O serie de diagnóstico. Se vuelve al coordinador por dirección EL1 fija. En caso de ambos extremos vacíos, se devuelve EDEADLK al segundo intento de bloqueo en lugar de dejar ambos dormidos. La prueba deliberadamente usa ticks para forzar IRQ; IPC no espera por sondeo. Shell serie continúa usando sondeo EL0; UART IRQ se pospone, así como un idle con todos los procesos esperando eventos externos.

## ABI experimental v1 (solo perfil IPC)

| x8 | Operación | x0, x1, x2 | Resultado |
|---:|---|---|---|
| 8 | send | destino (ID 1 o 2), ptr R, longitud 1..64 | longitud, o error; cola llena EAGAIN |
| 9 | receive | ptr RW, capacidad 1..64, flags 0=no bloqueante, 1=bloqueante | longitud, o error; cola vacía EAGAIN / espera |

Identidad del remitente proviene de la ranura activa, no de un argumento. Se concede solo comunicación al peer de la sesión, nunca a uno mismo. Dos colas FIFO de dos mensajes de hasta 64 B; no heap. EINVAL -22, EACCES -13, EAGAIN -11, EPIPE -32 (peer cerrado), EFAULT -14, EMSGSIZE -90, EDEADLK -35. Sin nombres globales, creación dinámica de extremos, envío bloqueante ni múltiples lectores. Copia transaccional: origen completo validado y copiado antes de encolar; peek, destino completo RW validado, copia y consume después. Buffer insuficiente/EFAULT no cambia la cola. Si se bloquea, guardar frame y revalidar bajo la rama receptora al despertar. Al salir un extremo se limpia su inbox, mensajes ya enviados sobreviven para lectura del peer, y se despierta su peer bloqueado. Descriptores VFS se mantienen privados y reaper los cierra.

## Memoria compartida explícita

Una hoja de 4 KiB en VA fija 0xc01fc000 (inmediatamente antes de guardia) tiene el mismo marco PA pero permisos A RW/NX y B R/NX. La sesión es dueña del marco, no ninguna rama; no está en la ventana de copia syscall, para no usar una capacidad de lectura/escritura indirectamente. Se valida que no coincide con ningún marco privado y que la hoja estaba vacía. El kernel comprueba permisos efectivos con AT S1E0R/W y descriptor; la escritura de B provoca Data Abort de permiso L3. Al terminar el primer extremo, se retiran ambas hojas desconectadas, TLBI, cero de marco y liberación una sola vez. El otro extremo puede seguir usando su memoria privada e IPC pero no la página compartida. No se ofrecen grants dinámicos, tamaño variable, compartición ejecutable ni IPC para procesos arbitrarios. En el caso de error durante la preparación, se descartan las ramas y se limpia la capacidad de compartición.

## Pruebas

Mailbox: FIFO, wrap, cola llena, longitudes/identidades inválidas, peek sin consumo, cierre/retención de mensajes. Dos sesiones QEMU por arranque (exit de ambos, y fallo de escritura RO de B). Cada una comprueba marcas .data privadas, transferencia y cola llena, receive EFAULT y EMSGSIZE sin consumir, bloqueo/despertar, EDEADLK, cierre de peer y EPIPE, copia indirecta a página compartida prohibida, IRQ reales, revocación y recuperación física; los dos procesos dejan deliberadamente un FD para probar reaper. Se exige IRQ adicional después de todas las retiradas. Se conservan las diez sesiones de arranque anteriores y se añaden cuatro (ReleaseSmall/Debug 32/64 MiB). Medidas y resultados CI pendientes.

## Límites
Dos instancias predefinidas, modo experimental de prueba separado; no shell concurrente ni GUI; no permisos dinámicos, SMP, hardware físico ni garantías de latencia. En caso de error interno se detiene el kernel (fail-stop); el límite de 256 reanudaciones es un watchdog de autoprueba y no un mecanismo general de planificación.
