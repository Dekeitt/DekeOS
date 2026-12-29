# Hito 06 — Multitarea preventiva EL1

## ¿Qué significa multitarea?

Con un solo núcleo no se ejecutan dos instrucciones de dos hilos al mismo tiempo. El reloj interrumpe al hilo activo; el kernel conserva su estado y elige otro. Cuando el primero vuelve, continúa en la instrucción que indica ELR_EL1, con registros y pila originales. No depende de que el hilo llame a yield.

```mermaid
flowchart TD
    W["Hilo activo EL1h"] --> I["CNTP PPI 30: IRQ"]
    I --> S["Vector: salvar frame en su pila"]
    S --> T["Rearmar CNTP, tick++, EOI"]
    T --> Q["Scheduler: siguiente ready"]
    Q --> R["Retorno Zig: x0 = frame elegido"]
    R --> P["Ensamblador: SP = x0"]
    P --> E["Restaurar + ERET"]
    E --> W
```

La entrada 5 de VBAR_EL1 salva el frame de 816 B. En el retorno síncrono (BRK o Data Abort recuperable) el puntero no cambia; en el IRQ reconocido puede apuntar a una pila distinta. El cambio de SP ocurre después de que todas las funciones Zig de la IRQ han retornado. De lo contrario se perdería el frame de llamada del manejador.

## Pila y contexto

```text
Direcciones mayores:  cima de pila (alineada a 16)
                      ┌────────────────────────┐
                      │ locales del hilo       │  SP antes de IRQ
                      ├────────────────────────┤
                      │ 816 B frame excepción  │  SP guardado en TCB
                      │ x0..x30, slot          │
                      │ ELR/SPSR, ESR/FAR       │
                      │ FPCR/FPSR, q0..q31      │
                      ├────────────────────────┤
                      │ pila auxiliar del IRQ  │  retorna antes del cambio
                      │ espacio disponible     │
                      ├────────────────────────┤
Direcciones menores:  │ 16 B canario doble     │  base PMM alineada 4 KiB
                      └────────────────────────┘
                  dos páginas físicas contiguas (8192 B)
```

SP se recupera implícitamente sumando 816 B a la dirección del frame elegido. ELR y SPSR se restauran en los registros de sistema y ERET retoma la ejecución con el nivel y las máscaras correspondientes. Se preserva todo el banco SIMD y FPCR/FPSR, incluso registros volátiles de AAPCS64, porque una IRQ puede ocurrir en cualquier instrucción. ESR/FAR se capturan para diagnóstico y no se restauran. Registros de sistema no usados por estos hilos (TPIDR, SP_EL0, PAR) no se consideran contexto privado.

La reserva de pilas es contigua y transaccional, usando un nuevo método del PMM. Si se agota un tramo, aunque haya páginas sueltas, se devuelve OutOfMemory. Cada página se comprueba RW/NX e identidad. El canario no impide que una pila desbordada escriba memoria ajena: una página guardia requerirá cambiar el mapa y comprobar excepciones; el margen de 8 KiB no garantiza cualquier carga futura.

## Política

Tabla fija de tres hilos: 0 boot, 1 y 2 trabajadores. Se conservan estados empty, ready y running. Al recibir un tick se busca la siguiente entrada ready circularmente, se valida la pila de origen y destino, y se actualizan ambos estados. Si no hay otra entrada, se retorna al mismo frame sin contar una conmutación. Las operaciones de gestión se hacen desde boot y con IRQ enmascaradas.

```text
tick        0   1   2   3   4   5   6
ejecuta     0 | 1 | 2 | 0 | 1 | 2 | 0
            boot A   B   boot A   B   boot
```

El reloj conserva 10 Hz nominales. El quantum nominal de un tick es 100 ms; no se ha cronometrado la latencia efectiva. El kernel normal arranca solo boot (0 páginas de pila dinámica); el probe usa dos trabajadores, sin yield, y tras volver a boot retira ambos y devuelve las cuatro páginas. No se reserva ni libera memoria dentro de IRQ. En el futuro habrá que proteger cualquier uso del heap o PMM de una preempción concurrente; aún no existe API de locks ni de IRQ save/restore.

## Pruebas y criterios

- Host Zig: tramos contiguos, reservas y regiones disjuntas, límites y rollback, reutilización, cruce de palabra bitmap; round robin con frames distintos, rechazos de pilas/frames inválidos, eliminación solo desde boot, huecos, tabla llena y retorno al mismo hilo.
- QEMU probe: creación de ambas pilas, comprobación de rangos/alineación/mapeo, rechazo de tercera creación, cuatro páginas obtenidas; al menos seis cambios reales y dos quanta por trabajador. Cada IRQ de trabajador exige progreso nuevo, examina ELR/SP/SPSR y patrones diferenciados en GPR, q0/q31 completos, FPCR/FPSR y pila, además de los canarios del scheduler. El bucle assembly vuelve a comprobar los patrones tras ERET. No es una prueba exhaustiva de cada patrón de cada registro.
- Se verifica el recorrido 0→1→2→0, se retiran los trabajadores y se recuperan las cuatro páginas. Después se espera al menos una IRQ adicional para confirmar que el reloj sigue funcionando sin otros hilos.
- El host valida orden, direcciones y contabilidad, además de los hitos antiguos. Las pruebas se ejecutan en ReleaseSmall y Debug, normal 32 MiB y probe 32/64 MiB.

## Resultados verificados

[CI #27, commit 383516b](https://github.com/Dekeitt/nano-os/actions/runs/52087653043): success. 21 pruebas Python, 19 pruebas Zig (21/21 pasos del build test en cada modo), seis arranques QEMU. Zig 0.15.2, QEMU virt-8.2.

| Modo | ELF normal | PT_LOAD normal | ELF pruebas | PT_LOAD pruebas |
|---|---:|---:|---:|---:|
| ReleaseSmall | 25.120 B | 40.416 B | 37.504 B | 50.008 B |
| Debug | 1.241.232 B | 192.948 B | 1.304.504 B | 227.476 B |

Frente a hito 05 normal (ReleaseSmall): +16 B de archivo y +1392 B de PT_LOAD; sigue con 6 marcos de tablas, 7919 marcos libres y 0 páginas de heap/pilas dinámicas. El ELF de prueba ejercita la creación, retiro y trabajadores que no existen en el normal.

| Modo / RAM | Cambios | Quanta A/B | Contador A | Contador B | PMM antes/durante/después |
|---|---:|---:|---:|---:|---|
| ReleaseSmall / 32 MiB | 6 | 2/2 | 1208636 | 1507551 | 7913 / 7909 / 7913 |
| ReleaseSmall / 64 MiB | 6 | 2/2 | 1078268 | 1752036 | 16105 / 16101 / 16105 |
| Debug / 32 MiB | 6 | 2/2 | 3884897 | 3950165 | 7870 / 7866 / 7870 |
| Debug / 64 MiB | 6 | 2/2 | 3916487 | 3916058 | 16062 / 16058 / 16062 |

Los contadores son iteraciones observadas, no benchmarks de rendimiento; la carga del host y QEMU afecta sus valores. Solo se exige progreso nuevo en cada quantum. En los cuatro casos se registran 7 IRQ, la última después de recuperar pilas.

Salida real, ReleaseSmall 32 MiB:

~~~text
SCHED: slots=3 stack_pages=2 frame=816
NANO_SCHED_READY
SCHED: stack_a=0x0000000040117000 stack_b=0x0000000040119000 allocated=4 free=7909
SCHED: switches=6 quanta_a=2 quanta_b=2 count_a=1208636 count_b=1507551 restored=7913
NANO_SCHED_OK
TIMER: IRQ count=7
NANO_TIMER_OK
~~~

El arranque normal de 32 MiB conserva 7919 marcos libres (ReleaseSmall) o 7881 (Debug). El perfil de la CI no proporciona garantía de tiempo real ni de stack arbitrario. No se mide aún coste en ciclos, uso máximo de pila, velocidad de arranque o funcionamiento en placa física.

## Alcance

Sin procesos, EL0, SMP, prioridades, sleep, yield cooperativo, mutex, guard pages ni exit de hilo. Un hilo que retorna provoca error explícito; se retira explícitamente desde boot con IRQ bloqueadas. Sin cambios de ABI de aplicación. Véase [ADR-006](adr/0006-scheduler-el1.md).

> Evolución posterior: [Hito 07](07-modo-usuario.md) añade IRQ desde EL0, pero su contexto de prueba solo se ejecuta tras retirar ambos trabajadores EL1. El scheduler no conmuta todavía contextos de usuario ni cambia el formato de frame.

> Evolución posterior: [Hito 29](29-context-switch.md): el frame ocupa 352 B y el scheduler cambia q4–q31, FPCR y FPSR aparte.
