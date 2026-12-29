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
- SVC 10/11/12 solo compositor (lotes de rectángulos y, desde
  [H30](30-text-order.md), textos; presentar, esperar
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
Zig/QEMU verificados en CI (no están instalados aquí).

No hay Unicode/edición avanzada, almacenamiento persistente, ventanas
redimensionables, carga dinámica de apps, ASID, SMP, benchmarks de
latencia ni pruebas en placa. Cada cliente solo puede entregar una vista
de caracteres, no realizar dibujo arbitrario. Se conserva un solo FB y
las 78 páginas DMA del hito 14; las cuatro ramas se contabilizan aparte.

## Resultados medidos (CI #69, 27-12-2026)

[GitHub Actions](https://github.com/Dekeitt/nano-os/actions/runs/52136776310)
sobre `de3dff3672bd5002139ac1e2b86d56fa9a3f8b46`:
32 Python, 65/65 Zig, 88/88 pasos por modo y 26 arranques QEMU totales
(4 de apps). Todos los perfiles previos verdes, los seis sin crecimiento
ReleaseSmall. La primera CI #67 falló por espaciado de un operador y #68
por sombreado de un identificador; se corrigen antes de integrar.

| Perfil | ELF ReleaseSmall | PT_LOAD ReleaseSmall |
|---|---:|---:|
| Mínimo | 25120 B | 40860 B |
| Escritorio H14 | 62016 B | 79876 B |
| Apps H15 | 111216 B | 138204 B |

Apps Debug: ELF 1554864 B, PT_LOAD 395068 B. H15 no incorpora el código de
los cuatro ELF en el perfil mínimo; el ELF apps embebe cuatro imágenes
independientes. La imagen Debug del escritorio H14 cambia a 1478816 B /
328876 B por reorganización del helper de entrada, su ReleaseSmall
permanece igual.

| RAM / modo | Libres antes | Libres durante | Libres tras salir |
|---|---:|---:|---:|
| 32 MiB ReleaseSmall | 7894 | 7791 | 7894 |
| 64 MiB ReleaseSmall | 16086 | 15983 | 16086 |
| 32 MiB Debug | 7830 | 7727 | 7830 |
| 64 MiB Debug | 16022 | 15919 | 16022 |

Por sesión: 78 páginas DMA + 25 páginas privadas (7 compositor, 6 cada
cliente; incluyen tablas) = 103 páginas, 412 KiB, recuperadas. Router
estático 984 B; cada canal mantiene dos colas de dos mensajes de 64 B.
No se asignan grants ni framebuffer adicional. No se mide RAM mínima
total ni tiempo de CPU.

- Exactamente 26 mensajes, 28 bloqueos, 95 reanudaciones, 1 preempción,
  14 denegaciones, 6 punteros inválidos, 1 Data Abort de lectura EL0
  (ESR 0x9200000f, FAR 0xa000000, lectura denegada) y 2 archivos en RAM.
- Calculadora retira 6 marcos al pulsar F10; compositor, editor y
  explorador siguen procesando input real y finalmente salen con status 0;
  cero FD abiertos y mensajes descartados al retirar.
- 80 capturas QMP exactas, 20 por sesión. 19 actualizaciones parciales
  transfieren 2075648 B frente a 5836800 B de 19 pantallas completas
  (-64,44% de bytes de región; no mide tráfico total, latencia ni FPS).
  Movimiento del cursor 4032 B (-98,69%). El perfil H14 conserva sus
  28 capturas y GFX sus 8; 116 capturas gráficas exactas en toda CI.

![QMP: nota guardada y leída por otro ELF y cálculo 2+3](capturas/hito-15-qemu.png)

PNG de fase 13 emitido por QMP (1698 B, idéntico en ambos modos), SHA-256
de los píxeles RGB: `94ab59f0612ccb5356e93863ea43e9b601000b52582ba1471cae1684127e5e86`.

Siguiente hito 16: almacenamiento persistente con imagen desechable.
Por ahora no hay IRQ de entrada, aplicaciones lanzables dinámicamente,
compositor con movimiento de ventanas en el perfil apps, internacionalización,
pruebas humanas o en hardware real ni prueba del paso apps-image.
