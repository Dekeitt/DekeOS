# Hito 20 — Reposo eficiente (tickless idle)

Estado: verificado en CI #110 (28-12-2026). QEMU virt-8.2, AArch64,
Zig 0.15.2; un solo núcleo, sin nueva ABI ni asignaciones dinámicas.

## Auditoría y alcance

En el escritorio persistente, el coordinador solo espera entrada cuando
ninguno de los cuatro contextos está READY y el compositor está bloqueado
en INPUT. Las operaciones de GPU y disco son síncronas y se realizan
antes de llegar aquí. El resto de los perfiles conserva el temporizador
periódico de 10 Hz; también el perfil persistente si se selecciona
`-Dinput-irq=false` (la entrada por sondeo necesita el tick).

Se separa el tiempo transcurrido del contador de interrupciones. En el
perfil persistente, `info(1)` conserva la unidad nominal de 100 ms,
pero lee (CNTPCT - origen)/quantum, con resta modular, en lugar de contar
interrupciones. No cambia la ABI binaria; no es RTC, no se ajusta en
función del host ni promete una hora de pared. Los probes históricos
siguen contando IRQ reales para sus aserciones.

## Implementación

1. IRQ CPU enmascaradas; drenar ambas colas (incluyendo eventos descartados).
2. Si no queda trabajo, deshabilitar CNTP, retirar solo el PPI de nivel
   del reloj pendiente (DSB, ICPENDR, DSB). No tocar pending de entrada.
3. DSB, WFI con DAIF.I=1, habilitar IRQ para atenderlas y volver a
   enmascarar; comparar generación de IRQ de entrada. No hay ventana
   entre comprobar colas y dormir con IRQ ya atendida.
4. Si hay entrada IRQ, rearmar el quantum periódico antes de volver a
   sondear/entregar eventos y ejecutar EL0. Si solo hay un despertar
   espurio, repetir WFI. Se conserva la preempción EL0.
5. Tras retirar DMA y procesos (o FAT rechazada), armar un plazo relativo
   de un quantum en CNTP_TVAL. La IRQ de plazo deshabilita CNTP antes
   del EOI, no se rearma. Exigir exactamente una IRQ, el contador
   transcurrido >= quantum y ENABLE=0. El kernel terminado queda en WFI.
   Es un plazo concreto para validar despertar temporal bajo demanda;
   no un gestor general de timeouts para tareas.

No se afecta el plazo de VirtIO Block (ya usa CNTPCT) ni se deshabilita
el tick mientras un proceso está activo. No se altera el scheduler de
otros perfiles, la MMU, las colas de IPC ni los permisos.

## Pruebas y benchmark

A = periodic, B = tickless, ambos IRQ y GPU precisa. Alternar orden por
RAM; Small 8/32/64 MiB, Debug 32/64 MiB. H18 y H19 mantienen explícitamente
`-Didle-tickless=false` en ambos lados para aislar sus factores.

```sh
zig build persistent-image -Didle-tickless=false -Didle-benchmark=true -Dinput-benchmark=true --prefix /tmp/nano-idle-a
zig build persistent-image -Didle-tickless=true -Didle-benchmark=true -Dinput-benchmark=true --prefix /tmp/nano-idle-b
python3 tests/idle_performance.py --periodic /tmp/nano-idle-a/bin/nano-persistent.elf --tickless /tmp/nano-idle-b/bin/nano-persistent.elf
```

Marcas WAIT/WAKE antes de WFI y después de IRQ, CNTPCT, reloj en quanta,
IRQ de reloj, WFI, entrada y estado ENABLE. Seis ventanas de reposo por
sesión seguidas de edición, guardado (FLUSH), foco, movimiento y ráfaga.
Comparar reloj con diferencia de contador (redondeo máximo un quantum),
cero IRQ de reloj durante reposo B, estado ENABLE, secuencia de frames,
seis transiciones de ráfaga, 104 páginas dinámicas, disco íntegro esperado.
Test gráfico de calentamiento en ELF instrumental: el primer evento
después del reposo mantiene el GUI ejecutable hasta avanzar tres quanta
del reloj, con SVC info(1), de forma que el reaper exige >=2 preempciones.
Esto no forma parte del binario normal ni de latencias medidas.

Tiempo de CPU de QEMU desde /proc/PID/stat (utime+stime), solo durante
ventanas host de reposo, no durante respuesta; cuantización en CLK_TCK.
Tiempos de QMP a frame y captura por separado; no umbrales de tiempo,
no energía física, no extrapolar a una placa ARM. Muestras originales archivadas tras CI.

## Límites

No hay SMP, suspensión profunda, IRQ de GPU/disco, API de suspensión
temporizada EL0 ni planificación tickless general. El reloj monotónico
de este perfil se inicia en timer.prepare y usa quantum entero; QEMU
CNTFRQ es divisible por 10. Pendiente acordar placa física.


## Resultados verificados

[CI #110](https://github.com/Dekeitt/nano-os/actions/runs/52248334589),
commit `e8553f0c720cb66a3a8326aeb4489a75502ddd65`: success.
42/42 Python, 80/80 Zig, 124/124 pasos por modo. 68 smoke
(20 persistentes), 42 benchmark H17a, 10 H18, 10 H19 y 10 H20.
H19 conserva 455 frames y 440 capturas exactas; H20 120 frames,
100 capturas exactas, 240 eventos entregados (24 por sesión),
60 ventanas medidas (30 por variante); en las cinco combinaciones
se conserva guardado 1 escritura / 1 FLUSH y disco íntegro esperado.
[Muestras originales](benchmarks/h20-idle-performance.json).

| Perfil / MiB | IRQ reloj A → B | WFI medidos A → B | Ticks monotónicos A → B | Preempciones EL0 A → B | Plazo B (ms) |
|---|---:|---:|---:|---:|---:|
| Small 8 | 51 → 0 | 57 → 6 | 51 → 51 | 3 → 3 | 100,374 |
| Small 32 | 50 → 0 | 56 → 6 | 51 → 51 | 4 → 3 | 100,588 |
| Small 64 | 51 → 0 | 57 → 6 | 51 → 51 | 3 → 3 | 100,497 |
| Debug 32 | 51 → 0 | 57 → 6 | 51 → 51 | 3 → 3 | 100,850 |
| Debug 64 | 51 → 0 | 57 → 6 | 51 → 51 | 3 → 3 | 100,676 |

Total ventanas: tiempo invitado 25.099,649→25.082,232 ms, 254→0
IRQ de reloj, 284→30 invocaciones WFI (-89,44 %), 255→255
ticks monotónicos. Sesión completa: 309→50 WFI (-83,82 %),
259→0 despertares de solo reloj, 405→405 sondeos y 120→120
eventos, 16→15 preempciones reales; los cinco B tienen 3
preempciones cada uno. Los cinco plazos one-shot son 100,374–100,850
ms para quantum de 100 ms y el comparador queda deshabilitado. No se
mide una garantía de latencia, ni se afirma que todos los WFI sean
entradas físicas a estado de bajo consumo.

Tiempo host observado para las ventanas de reposo (entre lecturas de
/proc/PID/stat): 24.009,238→24.009,629 ms, 60→0 ms contabilizados
de CPU QEMU. CLK_TCK=100 (10 ms resolución); los cinco A registraron
10/0/10/20/20 ms; los cinco B 0. No es CPU/energía física nula y no
proporciona una estimación fiable de porcentajes de ahorro eléctrico.
Los tramos host e invitado son distintos.

Ejemplo 32 MiB Small, evento QMP→marcador frame (ms), n=2 en edición,
n=1 por otra carga; incluye instrumentación de ambos lados.

| Carga | A periódico | B tickless |
|---|---:|---:|
| Edición (mediana) | 1,649 | 2,236 |
| Guardado | 26,910 | 28,229 |
| Foco | 1,466 | 1,543 |
| Ratón | 1,795 | 1,872 |
| Ráfaga (último frame) | 3,560 | 3,862 |

No se impone umbral de latencia host. Las observaciones de esta
configuración muestran coste adicional pequeño y variabilidad, no
permiten atribuir todas las diferencias al rearme. Todas las capturas
son exactas y se preserva el número de eventos.

| Perfil normal | ELF B H19→H20 | PT_LOAD B H19→H20 | Páginas libres restauradas 32/64 MiB |
|---|---:|---:|---|
| Persistente Small IRQ | 119408 → 119408 | 148672 → 148692 | 7892 / 16084 |
| Persistente Debug IRQ | 1646008 → 1653128 | 444508 → 445684 | 7819 / 16011 |
| Kernel mínimo Small | 25120 → 25120 | 40860 → 40860 | — |

104 páginas dinámicas (416 KiB) recuperadas en todos los pares,
78 gráficos/entrada + 25 privadas + 1 bloque. Small normal 8 MiB
restaura 1748 páginas (1644 durante sesión, 6,42 MiB libres).
Small PT_LOAD +20 B, mismo conteo de páginas que H19; Debug +1176 B,
+1 página estática frente H19. Instrumentado Small A/B ELF 123504 B
ambos, PT_LOAD 149164→149540; Debug 1653248→1655384 B ELF y
446252→447364 B PT_LOAD. A/B páginas restauradas iguales para cada
par, Small 1747/7891/16083, Debug 7819/16011. No comparar tamaño
instrumentado con imagen normal. Otros perfiles mantienen el
comportamiento periódico; no afirmar tamaños Debug idénticos.

Siguiente propuesta H21: estudiar reducir sondeo activo de VirtIO
Block durante operaciones pendientes usando IRQ, WFI y plazo real
sin afectar recuperación, FLUSH ni perfiles históricos.
