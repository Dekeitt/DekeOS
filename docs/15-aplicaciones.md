# Hito 15 — Aplicaciones gráficas independientes

Perfil `nano-apps.elf` (Zig 0.15.2, AArch64, QEMU virt-8.2). Cuatro
ELF estáticos privados: compositor, editor, calculadora y explorador.
Los tres clientes intercambian vistas de texto y teclas con el compositor;
no pueden dibujar ni leer la entrada física. El escritorio del hito 14
se conserva sin alterar su contrato: este perfil tiene ventanas en mosaico
y foco independiente, no ventanas móviles del perfil anterior.

```text
             teclado/ratón --> compositor EL0 --> GPU
                                vista ^ | tecla
                       +--------------+-+--------------+
                       |              |                |
                  editor ELF      calc ELF       explorador ELF
                       |                               |
                escritura VFS                 listado/lectura VFS
                    \__________ RAM disk ____________/
 EL1: canales privados, 4 ramas desconectables, preempción, reaper, DMA
```

## Ejecutar y controles

```sh
zig build apps
zig build apps-image
zig build test --summary all
zig build test -Doptimize=Debug --summary all
```

Tab / clic: foco; Esc: salida de toda la sesión. Editor: letras
mayúsculas, números, espacio y signos básicos según mapa físico US,
backspace, hasta 40 caracteres en dos filas; F2 guarda `/note.txt` en RAM.
Calculadora: dígitos, + (teclado numérico), -, *, /, Enter o =, C limpia;
operaciones enteras acotadas (división truncada, detecta cero).
Explorador: F5 lista raíz, flechas arriba/abajo eligen, Enter previsualiza
hasta 20 bytes (solo ASCII visual). La lectura del archivo no modifica el
editor. Estado sin persistencia tras reiniciar. En calculadora F10 es
una sonda explícita experimental de lectura MMIO prohibida: mata solo
ese cliente y el escritorio debe continuar.

## ABI y permisos

- IDs 1 compositor, 2 editor, 3 calculadora, 4 explorador, fijados por EL1.
- SVC 8 `send(dest, ptr, len)`, máximo 64 bytes, FIFO de dos entradas,
  EAGAIN si llena, EPIPE si peer retirado. Reutiliza `Mailboxes` del hito 12
  tres veces; no se permite enviar/recibir entre clientes.
- SVC 13 `receive_from(peer, ptr, cap)`: bloqueante en el canal indicado,
  devuelve longitud o errno. No confundir con SVC 9 del perfil IPC de
  hito 12. Validar destino antes del bloqueo y otra vez al despertar.
- Vista de cliente: 3×20 ASCII, cuatro bytes reservados cero (64 B).
  Evento del compositor: u16 código EV_KEY. La aplicación no designa
  posición, propietario ni punteros en el mensaje.
- SVC 10/11/12 solo compositor (lotes de rectángulos, presentar, esperar
  entrada). Calculadora no tiene VFS; editor abre/escribe/cierra; explorador
  abre solo RO, lista y lee. Ficheros y tablas de handles propios de la
  sesión; no hay exec arbitrario ni IPC general.
- Activar solo una rama de usuario por turno, ERET con frame y SP_EL0
  preservados; comprobar peer PA inaccesibles, guardia, W^X y MMIO/DMA.
  Excepción no SVC de cliente provoca reaper selectivo fuera de excepción;
  cierre del compositor cierra los canales y despierta a los clientes.
  Preempción real de reloj, espera input por tick de 10 Hz (WFI en reposo),
  sin IRQ de entrada. No hay grants compartidos en esta sesión.

## Pruebas

QMP envía teclado/ratón al perfil con cuatro ELF; compara 20 capturas
completas con oráculo en Python: editor escribe HI y guarda, calculadora
2+3=5, explorador actualiza lista y lee NOTE.TXT con HI, fallo MMIO
intencionado de calculadora, editor sigue activo; después salida ordenada,
PMM exacta y tick posterior. 32/64 MiB, ReleaseSmall/Debug. Cada cliente
prueba denegación de dibujo/entrada, IPC directo y punteros EL1;
dos prueban límites VFS. Pruebas nativas del router, vistas, editor y
calculadora. 32 Python existentes y sintaxis smoke aprobadas localmente;
Zig/QEMU pendientes en CI (no están instalados aquí).

No hay Unicode/edición avanzada, almacenamiento persistente, ventanas
redimensionables, carga dinámica de apps, ASID, SMP, benchmarks de
latencia ni pruebas en placa. Cada cliente solo puede entregar una vista
de caracteres, no realizar dibujo arbitrario. Se conserva un solo FB y
las 78 páginas DMA del hito 14; las cuatro ramas se contabilizan aparte.
