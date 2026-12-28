# Hito 20 — Reposo eficiente (tickless idle)

Estado: implementado en rama, pendiente de CI. QEMU virt-8.2, AArch64,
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
no energía física, no extrapolar a una placa ARM. Muestras originales
cuando CI finalice.

## Límites

No hay SMP, suspensión profunda, IRQ de GPU/disco, API de suspensión
temporizada EL0 ni planificación tickless general. El reloj monotónico
de este perfil se inicia en timer.prepare y usa quantum entero; QEMU
CNTFRQ es divisible por 10. Pendiente acordar placa física.
