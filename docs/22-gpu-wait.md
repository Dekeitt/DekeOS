# Hito 22 — Auditoría de la espera de VirtIO GPU

## Auditoría

El escritorio persistente compone mediante un framebuffer 320×240 XRGB8888
compartido por identidad solo con EL1 y el dispositivo. La cola split
GPU de control tiene dos descriptores (petición y respuesta), una única
petición síncrona y un fence creciente por comando. El compositor EL0
cede al coordinador antes de presentar; no hay otro EL0 ejecutándose
durante la espera. Los perfiles gráficos históricos conservan su
sondeo acotado por número de iteraciones, el alcance nuevo se limita
al perfil persistente. El backend Block mantiene sus propias rutas y
contadores.

La variante histórica de GPU hacía hasta 20 millones de lecturas de
`used.idx` por comando. Ese límite depende de la velocidad de CPU. Un
comando de GPU 2D cercano puede ser mucho más corto que una operación
lenta de disco; evitar sondeo no garantiza menor tiempo de ejecución.
Por eso se mide IRQ como alternativa experimental y no se cambia el
default hasta evaluar los resultados.

## Diseño

- Las dos variantes de persistente tienen límite de 3 s basado en el
  contador físico; A consulta el plazo cada 256 lecturas, B arma
  CNTP_CVAL absoluto solamente si la respuesta sigue pendiente.
- `virtio_irq.zig` factoriza la ruta DTB/SPI, máscaras GIC, ACK de
  InterruptStatus y contadores por transporte. Dos tipos distintos,
  Block y GPU, conservan instancias independientes, sin punteros a
  objetos de pila, ni acceso a DMA ni asignación dentro de ISR.
- Revisar `used.idx` con DAIF.I=1, WFI con IRQ pendiente capaz de
  despertar, atender IRQ y volver a comprobar. Una indicación de
  cola no prueba fin de DMA; verificar siempre índice, id, longitud,
  tipo de respuesta y fence original. Verificar cambios de config.
- Se reutiliza el comparador del timer de H21 únicamente mientras
  el coordinador EL1 está esperando, sin concurrencia de solicitudes,
  y se rearma el quantum al salir. No cambia la ABI del reloj ni
  el scheduler. La entrega de eventos a EL0 permanece síncrona.
- Error post-publicación: `ready=false`, no enviar otra petición,
  no reciclar cola ni framebuffer hasta confirmar reset MMIO. El
  propietario de ambos conserva el camino de limpieza según reset.
  Los perfiles históricos no pasan a IRQ.


## Prueba de timeout y IRQ espuria

Imagen de prueba exclusivamente: `-Dgpu-irq=true -Dgpu-timeout-probe=true
-Dblock-irq=false -Dinput-irq=false`. Prueba la ruta DTB de GPU aun si
las otras IRQ VirtIO están deshabilitadas. Reservar 75 páginas del
framebuffer y una de cola; configurar, crear recurso, adjuntar y asignar
scanout (fences 1–4). Publicar una transferencia sin doorbell, provocar
un SPI GPU con GICD_ISPENDR y sin nuevo evento del dispositivo. Exigir
que no se complete la transferencia: IRQ vacía atendida, espera de
plazo absoluto, IRQ real de CNTP, comparador deshabilitado. Verificar
fence 4, rechazar reintento, todo DMA retenido y reset posterior con
recuperación exacta de las 76 páginas. Una IRQ periódica posterior
comprueba que el mecanismo de planificación se restauró. El disco
RO desechable no se monta ni modifica y no hay aplicaciones EL0.
No se simulan errores de reset, GPU física ni cambios de resolución.

## Reproducción del benchmark

Zig 0.15.2, QEMU virt-8.2, Cortex-A53 único, TCG, GICv2. Daño gráfico
preciso, reposo tickless, entrada y disco IRQ en ambos lados del A/B.
Reutilizar exactamente la sesión de H19: edición, cambio de foco,
ratón cercano y salto largo, borde/saturación y ráfaga. Píxeles
comprobados contra el oráculo QMP, disco RO intacto; exigir igualdad
de comandos, fences, bytes, regiones, raster y páginas recuperadas.
Alternar orden A/B por RAM. Medición por comando desde publicación
antes de notificar hasta validación, antes de su propia salida UART:
consultas de espera a used.idx, WFI, IRQ y tiempo físico invitado.
Tiempo de CPU QEMU mediante /proc/PID/stat y tiempo host de sesión
completa; incluyen QMP, raster, disco, arranque e instrumentación.
Los tiempos de frame incluyen las marcas UART emitidas por los comandos
anteriores. No son métricas de energía ni garantías en hardware real.

```sh
zig build persistent-image -Dgpu-irq=false -Dgpu-wait-benchmark=true -Dgpu-benchmark=true -Dinput-benchmark=true --prefix /tmp/nano-gpuwait-a
zig build persistent-image -Dgpu-irq=true -Dgpu-wait-benchmark=true -Dgpu-benchmark=true -Dinput-benchmark=true --prefix /tmp/nano-gpuwait-b
zig build persistent-image -Dgpu-irq=true -Dgpu-timeout-probe=true -Dblock-irq=false -Dinput-irq=false --prefix /tmp/nano-gpuwait-timeout
python3 tests/gpu_wait_performance.py --poll /tmp/nano-gpuwait-a/bin/nano-persistent.elf --irq /tmp/nano-gpuwait-b/bin/nano-persistent.elf --timeout /tmp/nano-gpuwait-timeout/bin/nano-persistent.elf
```

Repetir con Debug (`--label Debug --memory 32 64`). A/B anteriores
H18–H21 fijan `-Dgpu-irq=false`, manteniendo referencias de sondeo,
aunque el sondeo persistente usa ahora un plazo físico. Además, probar
la imagen GPU IRQ normal, con `-Dblock-irq=false`, mediante guardado,
reinicio, RO, FAT corrupta, aislamiento y recuperación de persistencia.

## Resultados A/B — 28-12-2026

[CI #129](https://github.com/Dekeitt/nano-os/actions/runs/52254179756),
commit `49680c2d3246d74795bc2ba519f9a7353452d14e`: success. 46/46
Python, 80/80 Zig, 124/124 pasos por modo. Regresiones H01–H21.
H22: 10 sesiones A/B, 450 frames, 440 capturas exactas, 1130
comandos con fences equivalentes, 2 probes de timeout/IRQ vacía y
8 arranques de persistencia sin instrumentación con GPU IRQ y disco
por sondeo. Se recuperaron las 104 páginas dinámicas. No se modificó
el disco RO; la prueba adicional de escritura/reinicio conserva FLUSH,
protecciones, rechazo FAT y bytes esperados.
[Muestras completas](benchmarks/h22-gpu-wait.json).

| Métrica acumulada (5 sesiones por lado) | A: sondeo | B: IRQ |
|---|---:|---:|
| Frames / capturas | 225 / 220 | 225 / 220 |
| Comandos | 565 | 565 |
| Transferencias / flush | 305 / 225 | 305 / 225 |
| Bytes transferidos | 3694120 | 3694120 |
| Consultas de espera a used.idx | 24323114 | 1113 |
| WFI | 0 | 548 |
| IRQ de GPU reconocidas (used) | 0 | 565 |
| Tiempo invitado sumado (ms) | 146,395488 | 51,501216 |
| Mediana petición (µs) | 55,280 | 74,256 |
| Mediana transferencia (µs) | 58,544 | 98,720 |
| Mediana flush (µs) | 39,280 | 60,912 |
| P95 petición (µs) | 1810,384 | 176,048 |
| P99 petición (µs) | 2047,184 | 337,952 |
| Máximo observado (µs) | 2245,792 | 454,112 |
| Solicitudes >=1 ms | 50 | 0 |
| CPU QEMU de sesión (ms) | 1990 | 1880 |
| Tiempo host de sesión (ms) | 12066,866 | 11419,175 |
| Mediana host QMP→frame (ms) | 3,379636 | 3,359367 |

Percentiles por rango más próximo (ceil(p*n)), ambos lados mismos 565
comandos, cinco combinaciones. Menos consultas de espera, -64,82 %
tiempo invitado acumulado y -90,28 % P95, pero +34,33 % mediana.
Se observa menor suma invitada en cada par. Las 50 esperas >=1 ms
aparecen en A, ninguna en B. Esto no implica que la latencia visual
mejore en esa proporción: mediana QMP→frame casi igual y el tiempo
host total, incluidas capturas, cambia -5,37 %; CPU QEMU -5,53 %
(resolución 10 ms). Las cifras incluyen instrumentación y la carga
host; no equivalen a energía ni a garantía de latencia física.

| Modo / RAM | Invitado sumado A→B (ms) | Mediana A→B (µs) | CPU host A→B (ms) |
|---|---:|---:|---:|
| Small 8 | 26,981 → 9,526 | 54,672 → 69,728 | 380 → 360 |
| Small 32 | 38,023 → 9,358 | 54,240 → 71,888 | 400 → 370 |
| Small 64 | 29,933 → 9,439 | 54,432 → 68,480 | 390 → 360 |
| Debug 32 | 24,408 → 11,894 | 60,384 → 82,992 | 410 → 400 |
| Debug 64 | 27,051 → 11,285 | 55,200 → 77,152 | 410 → 390 |

Los 565 IRQ de B son de cola utilizada, cero vacías/config en sesiones
normales; el probe separado inyecta una vacía y exige que no se
complete el comando. Resultados de timeout:

| Configuración | Tiempo invitado (ms) | IRQ vacía atendida | IRQ de plazo | Páginas retenidas y luego devueltas |
|---|---:|---:|---:|---:|
| Small 8 | 3003,232960 | 1 | 1 | 76 |
| Debug 32 | 3003,330784 | 1 | 1 | 76 |

En ambos casos ENABLE=0 al expirar, fence sigue en 4, reintento
rechazado y reset confirmado antes de recuperar cola/framebuffer.
El tick periódico se restaura. No se prueba reset fallido ni GPU física.

Huella instrumentada de CI #129 (no comparar con ejecutable normal):
Small ELF 127600 B ambos, PT_LOAD 152288→153488 B; mismas páginas libres
1746/7890/16082. Debug ELF 1674424→1681296 B, PT_LOAD 457164→460060 B,
7817/16009→7816/16008 páginas libres; una página estática adicional.
104 páginas dinámicas en todos los pares.

**Decisión:** la reducción consistente de esperas largas y tiempo
invitado sumado justifica activar B por defecto en persistente, aun con
mediana por comando mayor, manteniendo A (`-Dgpu-irq=false`) disponible.
Se requiere una CI adicional con GPU y Block IRQ ambos por defecto
antes de integrar; las pruebas históricas fijan GPU por sondeo.

Distribución por tipo (CI #129): transfers n=305, P95 1777,504→126,688
µs; flush n=225, P95 1827,872→84,496 µs. De las 50 peticiones A de
1 ms o más, 28 son transferencias, 21 flush y una destrucción del
recurso. La mejora de cola no queda limitada a inicialización/cierre.
No se identifica causalmente la planificación interna del host o TCG.

## Validación de la configuración por defecto — CI #130

[CI #130](https://github.com/Dekeitt/nano-os/actions/runs/52300076698),
commit `61718cae379940c1cec26d5979e01501b3742680`: success, 46/46
Python, 80/80 Zig, 124/124 pasos por modo. GPU y Block IRQ activos
simultáneamente en los arranques normales, 8/32/64 MiB Small y 32/64
MiB Debug (guardado/reinicio, RO, FAT corrupta; IRQ GPU y disco con
rutas independientes). 104 páginas dinámicas recuperadas, ninguna
página extra de DMA. Todas las comparativas históricas verdes.
Se repitieron 10 sesiones H22 y 2 probes con resultados equivalentes
para comandos, fences, bytes, 450 frames y 440 capturas;
[muestras de repetición](benchmarks/h22-gpu-wait-ci130.json).

| Métrica H22 | #130 A | #130 B |
|---|---:|---:|
| Consultas a used.idx | 16573213 | 1106 |
| WFI | 0 | 541 |
| IRQ used | 0 | 565 |
| Suma invitado (ms) | 176,017104 | 79,825392 |
| Mediana petición (µs) | 78,448 | 128,848 |
| P95 (µs) | 1762,704 | 277,056 |
| P99 (µs) | 2021,504 | 502,576 |
| Máximo observado (µs) | 2226,256 | 793,120 |
| Solicitudes >=1 ms | 67 | 0 |
| CPU QEMU (ms) | 2260 | 2200 |
| Tiempo host (ms) | 14139,005 | 14037,374 |
| Mediana QMP→frame (ms) | 4,067041 | 4,030602 |

Ambas CI muestran dirección equivalente de la reducción del tiempo
invitado sumado en los cinco pares por run, de la cola de latencia
y de las consultas. En #130 el tiempo total de host casi no cambia,
y la mediana de petición empeora: no extrapolar magnitudes entre
runners ni confundir una mejora de P95 de comandos con P95 visual.
La decisión se conserva. Los probes expiran a 3003,367936 y
3003,431168 ms, una IRQ vacía atendida y todas las 76 páginas
recuperadas tras reset, temporizador funcional.

| Perfil normal (ambos IRQ) | ELF H21 → H22 | PT_LOAD H21 → H22 | Páginas libres restauradas 32/64 MiB |
|---|---:|---:|---|
| Persistente Small | 123504 → 127600 | 149748 → 151320 | 7890 / 16082 |
| Persistente Debug | 1662304 → 1671920 | 449300 → 454620 | 7817 / 16009 |
| Mínimo Small | 25120 → 25120 | 40860 → 40860 | — |

Small +1572 B PT_LOAD / +1 página estática frente a H21; Debug
+5320 B / +1 página estática. 8 MiB Small normal restaura 1746 páginas,
1642 durante sesión. Las 104 páginas (416 KiB) dinámicas siguen
siendo 78 gráficos/entrada +25 privadas +1 disco, recuperadas.
Sin hardware físico, SMP, cancelación de DMA ni prueba de reset fallido.
Siguiente: [H23](https://github.com/Dekeitt/nano-os/issues/23), auditar
recuperación segura del espacio de arranque del DTB (hasta 255 páginas
si no hay reservas reales y se conserva la página de guarda; no es una
medición). No liberar reservas reales del firmware ni páginas del kernel.
