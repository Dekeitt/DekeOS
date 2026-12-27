# ADR-007 — Ventana EL0 temporal y rama de tablas desconectable

## Contexto

Hitos 01–06: espacio TTBR0 EL1 único, identidad RAM, tablas L1/L2/L3 de 4 KiB, W^X, MMIO Device, PMM, heap y scheduler EL1. No existe aún ABI de usuario, VMM general ni procesos.

## Decisión

- Mantener la raíz TTBR0 actual. Reservar exclusivamente L1[3] (VA 0xc0000000–0xffffffff) para la primera ventana EL0. Un L2 y un L3 temporales; hojas de 4 KiB: código 0xc0000000, datos 0xc0002000, pila 0xc0004000, cima 0xc0005000. Los huecos quedan inválidos. Sin bloques grandes ni alias de usuario adicionales.
- Código original assembly independiente de posición en una página RO/NX de kernel, dedicada y alineada a 4 KiB en .rodata del ELF probe. El único alias EL0 de ese marco es AP=11 RO/X, PXN=1, UXN=0, nG=1. No copia de instrucciones a un marco RW; no hace falta sincronizar la I-cache por código recién escrito. El mapa identidad del código sigue EL1 RO/NX. Datos y pila son marcos PMM distintos, inicialmente a cero, AP=01 RW, PXN/UXN=1, nG=1. Sus alias identidad son EL1 RW/NX (sin acceso EL0).
- Construir la rama desconectada con cuatro marcos (dos tablas y dos páginas privadas), rollback de fallos de reserva; comprobar identidad RW/NX de estos marcos y RO/NX de código reservado. Con IRQ enmascaradas publicar exclusivamente slot L1[3] si es inválido, después de barrera; DSB ISHST, TLBI VMALLE1IS, DSB ISH, ISB. Al retirar, invalidar el slot, sincronizar y solo después limpiar y liberar los marcos. No se reemplaza una entrada válida ni se divide un bloque. Preservar el resto de la raíz.
- EL0t con SP_EL0 privado, ERET desde EL1h; puente conserva SP_EL1, GPR callee-saved, q8–q15, FPCR/FPSR, SP_EL0 y DAIF; inicializa registros de usuario a cero excepto los seis argumentos explícitos de prueba. Vector 8 (sync) y 9 (IRQ) usan SP_EL1 y el frame existente de 816 B. SVC privado #0x4e42 exacto (no ABI): al terminar se valida ELR/SPSR y estado, reescribe ELR de frame a continuación de kernel constante y SPSR a EL1h enmascarado; el puente restaura el estado de boot. Nunca se toma un PC EL1 de un registro del usuario.
- La autoprueba ejecuta tras retirar ambos trabajadores EL1. IRQ real de CNTP en EL0 rearma fuente, EOI GIC y vuelve al mismo frame sin conmutar a otro hilo. El programa espera activamente una bandera que solo escribe ese IRQ. Se exige además una IRQ posterior a la retirada del espacio. El scheduler EL1 permanece sin cambios de formato. Normal sin programa demo ni marcos de ventana.
- Validar AP, UXN/PXN, nG, AT S1E0R/W, descriptores y siete abortos esperados con EC, IL, FSC, FAR, ELR, WnR cuando aplica y SPSR exactos; reanudar únicamente en la instrucción o continuación conocida. No implementar un manejador de fallos general. SVC solo válido tras completar toda la secuencia.

## Alternativas

Un TTBR0 nuevo por proceso es la solución futura de aislamiento entre usuarios; por ahora duplicaría tablas y exige ASID/TLBI por ciclo de vida, más cambio de contexto EL0. Modificar hojas activas arbitrarias exige break-before-make y rollback más general. Una rama publicada una sola vez en slot vacío y retirada después de usarla limita superficie y coste, permite demostrar hardware EL0 y es completamente reversible.

## Consecuencias y límites

Un único contexto de usuario construido por el kernel con código original y conocido; no cargar binarios externos ni ejecutar código no confiable arbitrario. El mapa kernel es privilegiado aunque comparte TTBR0. Sin separación entre múltiples espacios EL0, ASID por proceso, proceso/scheduler EL0, syscalls públicas, copy_from_user, salida de procesos, tratamiento general de excepciones, guardias de kernel o garantía de resistencia a ataques de canal lateral. El programa controla su propia pila; los huecos sirven de guardia de usuario pero no prueban todas las formas de desbordamiento. No se intenta ocultar direcciones públicas de prueba al propio programa. Si un fallo no coincide con lo esperado, detener en diagnóstico, no elevar privilegios. Se conserva la política de serialización de PMM/heap con IRQ bloqueadas.
