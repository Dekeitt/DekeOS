# Hito 21 — Espera eficiente de VirtIO Block

## Auditoría y alcance

El perfil persistente ya tenía una cola de cuatro descriptores, una
petición síncrona en vuelo, una página DMA privada de EL1 y un límite
medido con CNTPCT de tres segundos. Mientras el dispositivo completaba
la solicitud, la CPU leía repetidamente `used.idx` (sondeo activo).
La optimización evita ese trabajo sin modificar el backend FAT16 ni la
ABI, la granularidad de sectores (512 B), el scheduler o el diseño de
las colas. El perfil storage histórico conserva el sondeo.

## Diseño

```text
                  EL1: coordinador síncrono, DAIF.I=1
                             │
         descriptores → barrera → avail.idx → puerta MMIO
                             │
                      leer used.idx
                       /           \
                    listo         pendiente
                      │            │
                      │       armar CNTP_CVAL
                      │            │
                      │           WFI ←─ IRQ VirtIO / plazo / entrada
                      │            │
                      │      atender IRQ, enmascarar, volver a leer
                      │            │
                      ├────────────┘
                 validar used.idx, id, len, status y estado
                      │
               restaurar timer y devolver resultado (o fallo)
```

La ruta SPI se toma exclusivamente del DTB ya validado. La interrupción
lee `InterruptStatus`, reconoce sus bits de cola/configuración en
MMIO y termina en GIC EOI. No manipula descriptores DMA ni asigna
recursos. Una IRQ de cola (también tardía o espuria) es una indicación,
no una garantía de que un sector se haya leído; `used.idx` y los datos
de la respuesta siguen siendo autoritativos. Cambios de configuración
invalidan la sesión y requieren reset.

La comprobación y WFI se realizan con IRQ enmascaradas para que un SPI
pendiente no pueda consumirse entre ambas. Solo si la respuesta no
está lista, sustituir el quantum periódico por una comparación física
absoluta CNTP_CVAL = inicio + 3*CNTFRQ. Cada despertar atiende IRQ y
vuelve a comprobar; no reinicia el plazo. La IRQ del temporizador para
I/O deshabilita su comparador y no cambia de contexto. Se restaura el
quantum antes de volver a EL0. Si la finalización ya es visible en la
cola al comprobarla, se valida primero, igual que con el sondeo.

Un timeout o respuesta inválida después de publicar la petición marca
el transporte no listo: no se reutilizan ni copian datos DMA, y la
página queda reservada hasta reset confirmado; no se pierde el
requisito FLUSH ni se promete rollback de una escritura ya aceptada.
El plazo acota la espera de una respuesta ausente en QEMU, no es una
garantía de latencia física ni de persistencia frente a corte eléctrico.

## Reproducir

Zig 0.15.2, QEMU virt-8.2, un Cortex-A53 emulado TCG, GICv2, Linux host.
A (sondeo) y B (IRQ) usan la entrada IRQ, GPU precisa y reposo tickless;
solo difiere block-irq. La instrumentación no está en la imagen normal.

```sh
zig build persistent-image -Dblock-irq=false -Dblock-benchmark=true --prefix /tmp/nano-block-a
zig build persistent-image -Dblock-irq=true -Dblock-benchmark=true --prefix /tmp/nano-block-b
zig build persistent-image -Dblock-irq=true -Dblock-timeout-probe=true --prefix /tmp/nano-block-timeout
python3 tests/block_performance.py --poll /tmp/nano-block-a/bin/nano-persistent.elf --irq /tmp/nano-block-b/bin/nano-persistent.elf --timeout /tmp/nano-block-timeout/bin/nano-persistent.elf
```

Repetir con Debug y 32/64 MiB (`--label Debug --memory 32 64`).
Se alterna orden A/B por modo de carga y RAM. Disco FAT16 desechable,
sin límite y limitado (`-drive ...,iops=20`). Secuencia de escritura +
reinicio en cada combinación: nueve solicitudes (7 R, 1 W, 1 FLUSH),
cinco lecturas de reboot; debe coincidir la secuencia de comandos y LBA,
la imagen completa esperada y cada captura QMP. Las pruebas existentes
comprueban aislamiento, permisos, IPC, recuperación y errores FAT.
H18/H19/H20 fuerzan `-Dblock-irq=false` en ambos lados para conservar
sus comparaciones históricas. Aparte, se publica una lectura sin
notificación en una imagen de prueba RO (sin inyectar fallo en la
imagen normal): exige IRQ real de plazo, comparador parado, destino
intacto, DMA retenida, reintento rechazado, reset y devolución de
página; otra IRQ periódica posterior demuestra el rearme.

Medición invitada desde antes de notificar hasta validación, antes de
emitir el diagnóstico UART: sondeos de used.idx, WFI, IRQ y CNTPCT.
Se informa del tiempo host de sesión completa y hasta el primer frame
más utime+stime de QEMU en /proc/PID/stat. Son métricas mixtas (arranque,
gráficos, disco, QMP) con granularidad CLK_TCK, no tiempo puro de I/O;
comparar solo entre A/B bajo la misma carga y runner. No afirmar energía,
latencia en placa física ni comparaciones con otros SO sin misma carga.

## Límites

Un único disco, núcleo y coordinador; no hay I/O asíncrona, buffers por
petición, planificador de disco ni gestor de timeouts para tareas. El
reset aún es sondeo acotado y la GPU sigue siendo síncrona. El
comparador se comparte con el reloj de planificación solo cuando no
hay EL0 ejecutándose. La prueba de plazo no simula un fallo eléctrico
ni prueba cancelación de escrituras.

## Resultados verificados — 28-12-2026

[CI #120](https://github.com/Dekeitt/nano-os/actions/runs/52252138072),
commit `b3933ce4e7c712279acb566d7294cc33d548f6ae`: success. 44/44
Python, 80/80 Zig, 124/124 pasos por modo. Regresiones 68 smoke (20
persistentes), 42 H17a, 10 H18, 10 H19, 10 H20. H21: 40 sesiones +
2 probes de timeout; 300 capturas exactas (150 por backend), 280
solicitudes (140 por backend), diez escrituras y diez FLUSH por backend,
conservación de bytes del disco y secuencia de LBA en todos los pares.
[Muestras completas](benchmarks/h21-block-performance.json).

| Carga | Sin límite A | Sin límite B | 20 IOPS A | 20 IOPS B |
|---|---:|---:|---:|---:|
| Sesiones | 10 | 10 | 10 | 10 |
| Solicitudes | 70 | 70 | 70 | 70 |
| Consultas de espera a used.idx | 30542999 | 136 | 214207452 | 138 |
| WFI de espera de bloque | 0 | 66 | 0 | 68 |
| IRQ de bloque reconocidas | 0 | 70 | 0 | 70 |
| Tiempo invitado sumado (ms) | 156,166 | 152,825 | 1160,977 | 1106,193 |
| Mediana petición (ms) | 0,060464 | 0,110344 | 0,506248 | 0,470480 |
| CPU QEMU de sesión (ms) | 1740 | 1630 | 2610 | 1540 |
| Tiempo host de sesión (ms) | 4543,394 | 4556,375 | 5397,442 | 5425,143 |
| Mediana host hasta primer frame (ms) | 130,089 | 129,909 | 229,927 | 227,200 |

A = poll, B = IRQ. Consultas de espera (no cuentan todas las lecturas
de used.idx de validación) 244.750.451→274. Reducción de CPU de sesión
6,32 % sin límite / 41,00 % con 20 IOPS, medida con resolución 10 ms.
No se acelera el disco; el tiempo host total cambia +0,29 %/+0,51 %.
En carga libre se observa aumento de la mediana de petición por costes
adicionales y variabilidad, aun con suma invitada ligeramente menor.
No se atribuye toda diferencia al cambio ni se extrapola a energía.
En todos los pares limitados el sondeo disminuye en cada fase; las 140
IRQ de bloque de B se reconocen como used, cero cambios config/empty.
No hay simultaneidad de peticiones; la entrega de eventos a EL0 queda
pendiente hasta que regrese el coordinador, aunque las IRQ de entrada
se reconocen durante WFI.

| Probe sin notificar | Plazo solicitado (ms) | CNTPCT hasta fallo (ms) | IRQ del plazo | Comparador ENABLE |
|---|---:|---:|---:|---:|
| Small 8 MiB | 3000 | 3003,539216 | 1 | 0 |
| Debug 32 MiB | 3000 | 3003,694912 | 1 | 0 |

Ambos preservan el destino centinela, rechazan el reintento, retienen
una página hasta reset, recuperan exactamente la memoria inicial y
verifican un nuevo tick. Imágenes RO íntegramente idénticas. Las
pruebas no provocan un reset fallido ni una escritura a medio completar.

| Perfil normal | ELF H20 → H21 (B) | PT_LOAD H20 → H21 (B) | Páginas libres restauradas 32/64 MiB |
|---|---:|---:|---|
| Persistente Small IRQ | 119408 → 123504 | 148692 → 149748 | 7891 / 16083 |
| Persistente Debug IRQ | 1653128 → 1662304 | 445684 → 449300 | 7818 / 16010 |
| Kernel mínimo Small | 25120 → 25120 | 40860 → 40860 | — |

Small normal +1056 B PT_LOAD / +1 página estática frente a H20;
Debug +3616 B / +1 página estática. 8 MiB Small normal restaura 1747
páginas; 1643 durante la sesión. Las 104 páginas dinámicas (416 KiB)
se recuperan exactamente, sin nuevas de DMA. Instrumentado Small A/B
123504→127600 B ELF, 148928→150172 B PT_LOAD; Debug 1654632→1663424 B
ELF, 446340→450308 B PT_LOAD. B añade una página estática respecto a A
instrumentado, no confundir sus tamaños con los normales. Los perfiles
históricos conservan sondeo y comportamiento probado; no prometemos
identidad de sus tamaños debido al layout y codegen del temporizador.

Decisión: aceptar IRQ por defecto exclusivamente en persistente por
su beneficio bajo carga lenta, manteniendo el modo A y sin cambiar
ABI. Propuesta H22: aplicar auditoría equivalente a VirtIO GPU,
medir primero el coste de sus comandos cercanos y solo adoptar IRQ
si su coste/beneficio justifica el cambio; compartir la espera acotada
si simplifica sin generalizar el scheduler.
