# ADR-006 — Round robin EL1 mediante intercambio del frame

## Contexto

Ya hay excepciones AArch64 EL1h, GICv2, CNTP, PMM y MMU identidad RW/NX. El vector salva 816 B (x0–x30, ELR/SPSR, ESR/FAR para diagnóstico, FPCR/FPSR y q0–q31). No hay EL0, SMP ni espacio virtual por proceso.

## Decisión

- Mantener una tabla fija de tres entradas: boot y hasta dos hilos adicionales. Estado empty/ready/running, dirección baja/alta de pila, dirección de frame suspendido y contador de quanta seleccionados. Round robin recorre como máximo dos candidatos.
- Tras una IRQ CNTP real: rearmar fuente, actualizar ticks, completar EOI, seleccionar frame sin reservar memoria ni hacer I/O. El manejador retorna su dirección a x0; solo al salir de Zig, el ensamblador cambia SP a esa dirección, restaura registros y ejecuta ERET. Una excepción recuperada o IRQ especial retorna el mismo frame.
- Pila descendente independiente de dos páginas físicas contiguas (8 KiB) por hilo. Añadir allocateRun/freeRun al PMM: recorrer dentro de una región, modificar bitmap solo después de comprobar tramo completo; liberar solo después de validar todas las páginas. No se presupone que llamadas repetidas a allocate() produzcan continuidad. Validar RW/NX identidad de cada marco.
- Crear frame inicial de 816 B alineado 16 B en la cima; ELR=entry, SPSR=0x345 (EL1h, IRQ habilitada, D/A/F enmascaradas), x0/x1 argumentos, x30 retorno fatal hasta implementar exit. Resto de registros a cero.
- Canario doble de 16 B en la base de cada pila dinámica y control de rango/alineación del frame al conmutar. No equivale a una guard page ni detecta toda corrupción; el vector salva en la pila antes de poder comprobarla. El stack de boot conserva sus 16 KiB estáticos y solo comprueba límites de frame.
- Creación y retirada únicamente desde boot, IRQ enmascaradas. No se libera la pila activa; retirada de hilo ready y recuperación PMM antes de reactivar IRQ. La API no es un sistema de hilos general: no hay bloqueo, sleep, yield, exit, prioridades, sincronización ni ejecución de servicios por usuarios.
- El arranque normal crea solo la entrada boot; no gasta páginas de pila dinámica ni ejecuta trabajadores ficticios. El ELF de autopruebas crea dos trabajadores CPU-bound independientes, observa quanta reales y los retira desde boot.

## Alternativas

Copiar un contexto completo a una estructura externa aumenta tráfico y duplicación. Intercambiar punteros aprovecha el frame que ya existía. No hacemos lazy SIMD save: los compiladores pueden usar SIMD en cualquier hilo y el coste aún no se ha medido. Asignar pilas con el heap actual no admite 8 KiB y confundir marcos discretos con una pila continua sería incorrecto. Se evita implementar un VMM dinámico antes de EL0; la reserva contigua es suficiente en este perfil, pero puede fallar por fragmentación aunque queden páginas libres.

## Consecuencias

Todas las tareas comparten EL1 y el mismo TTBR0, sin aislamiento entre sí. El frame conserva SP_EL1 implícitamente por dirección y el PSTATE de retorno mediante SPSR. No preserva registros de sistema no usados por los hilos (p. ej. TPIDR, SP_EL0, PAR); las operaciones de memoria/AT y cambios de estado privilegiado deben seguir serializados con IRQ enmascaradas. Ningún acceso al heap o PMM concurrente o desde IRQ. La pila de 8 KiB ha de probarse en Debug, no es garantía para código arbitrario ni llamadas recursivas. La frecuencia nominal de 10 Hz se mantiene; 100 ms por quantum y tres entradas implican una espera potencial de dos quanta; no es una medición de latencia real.
