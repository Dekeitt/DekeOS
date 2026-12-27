# Hito 07 — Primer programa aislado en EL0

## Privilegios

Un hilo EL1 tiene capacidad de configurar la CPU, MMU y MMIO; un programa EL0 no. El objetivo es que un defecto del programa no pueda leer/escribir datos del kernel ni ejecutar páginas NX. No equivale todavía a ejecutar procesos arbitrarios de forma segura: la primera prueba es original y conocida, no una ABI.

```mermaid
flowchart TD
    K["EL1h: boot y SP_EL1"] --> P["Publicar rama EL0 y sincronizar TLB"]
    P --> E["ELR=entry, SPSR=EL0t, SP_EL0=cima"]
    E --> U["ERET: programa original EL0"]
    U --> F["Vector 8: abortos exactos / SVC privado"]
    U --> I["Vector 9: CNTP IRQ real"]
    I --> U
    F -->|"fallo esperado"| U
    F -->|"fin verificado"| R["ERET a continuación EL1 constante"]
    R --> X["Restaurar boot, retirar rama, TLBI, liberar"]
```

## Mapa de memoria

El espacio de direcciones virtuales de 39 bits usa TTBR0_EL1. Los índices L1 anteriores conservan MMIO, identidad RAM del kernel y alias de prueba del hito 04, todos sin permiso EL0. L1[3] queda reservado a una rama temporal.

| VA | Uso | EL0 | EL1 | AP | UXN/PXN |
|---|---|---|---|---|---|
| 0xc0000000 | Página de código dedicada | R-X | R-- | 11 | 0/1 |
| 0xc0001000 | Hueco | — | — | inválida | — |
| 0xc0002000 | Datos | RW- | RW- | 01 | 1/1 |
| 0xc0003000 | Hueco | — | — | inválida | — |
| 0xc0004000 | Pila descendente (cima 0xc0005000) | RW- | RW- | 01 | 1/1 |
| 0xc0005000 | Hueco | — | — | inválida | — |
| Resto de mapa kernel | Código/datos/MMIO | — | según sección | 00/10 | según sección |

AF=1, Normal WB/WA, Inner Shareable, nG=1 en las tres hojas de usuario. Código original ensamblado en .rodata (página completa y dedicada, sin datos de kernel ni relocaciones absolutas). El alias identidad original permanece RO/NX; no hay alias escribible de código. Los marcos nuevos de datos y pila conservan un alias identidad RW/NX privilegiado, no accesible desde EL0.

```text
TTBR0 / L1
 [0] -> MMIO privilegiado
 [1] -> RAM y kernel privilegiados
 [2] -> alias de prueba MMU privilegiado
 [3] -> L2 nuevo -> L3 nuevo -> 3 hojas de usuario (resto inválido)
                                │ código: página RO del ELF probe
                                │ datos: marco PMM nuevo
                                └ pila: marco PMM nuevo
```

Los cuatro marcos temporales (2 tablas + datos + pila) se devuelven tras desconectar la raíz de la rama y sincronizar TLB. La página de código está incluida en el tamaño cargable del ELF de prueba, no es un quinto marco dinámico. La operación no cambia entradas válidas, no divide bloques ni implementa mapeo general.

## Prueba real de permisos

El programa escribe 0x6e41 en sus datos y pila y comprueba la lectura. A continuación ejecuta siete instrucciones/operaciones deliberadas:

| Paso | Operación rechazada | Síndrome esperado |
|---|---|---|
| 1 | Leer dato de kernel | Data Abort lower EL, permiso L3 |
| 2 | Escribir dato de kernel | Data Abort lower EL, WnR=1, permiso L3 |
| 3 | Leer registro MMIO GICD_TYPER | Data Abort lower EL, permiso L3 |
| 4 | Escribir código de usuario RO | Data Abort lower EL, WnR=1, permiso L3 |
| 5 | Ejecutar datos NX | Instruction Abort lower EL, permiso L3 |
| 6 | Leer hueco de guardia | Data Abort lower EL, traducción L3 |
| 7 | Leer alias identidad físico de sus propios datos | Data Abort lower EL, permiso L2/L3 según hoja |

Cada fallo se valida de forma estricta: origen EL0t, vector 8, EC, IL, FSC, FAR y PC exactos, WnR y bits de fallo relevantes, fase de ejecución. El Instruction Abort tiene ELR igual al VA de datos, no al BLR; se recupera mediante un destino fijo tras BLR. El resto de fallos continúa en PC conocido. Para producción, un fallo no esperado debería finalizar el proceso, no detener todo el kernel; aquí se diagnostica como fatal.

AT S1E0R/W verifica además permisos efectivos de code/data/stack, todas las páginas MMIO, secciones kernel, alias identidad y huecos. No se permite ningún acceso EL0 a datos/kernel por el alias físico.

## IRQ y regreso

El bridge conserva las obligaciones AAPCS64 y el estado de SP_EL0, DAIF, FPCR/FPSR. No expone registros anteriores (excepto argumentos explícitos de diagnóstico). El programa espera una bandera en datos; vector 9 recibe una IRQ CNTP real en EL0, se rearma reloj y completa EOI antes de confirmar progreso. Retorna al mismo frame EL0. No se incluye al programa en round robin: la prueba ocurre después de recuperar los trabajadores EL1.

La finalización usa SVC #0x4e42 privado y exige PC, modo y todos los pasos/IRQ previos, valores en datos/pila y SP_EL0 correcto. El manejador redirige el frame a EL1h con PC de continuación constante y máscaras puestas. Se restaura SP_EL0 original y estado de boot, se comprueba que kernel y código no cambiaron, se elimina la rama y se exige que las tres VAs ya no traduzcan ni EL0 ni EL1; se libera y limpia memoria. El kernel habilita IRQ y espera otra para confirmar que sigue funcionando.

## Pruebas

Pruebas Zig de descriptores, rama desconectada, colisiones/guardias, rollback por agotamiento y protocolo exacto. Pruebas Python del oráculo de consola, orden de fases, direcciones, ESR/ELR/FAR/SPSR, SVC, contabilidad e IRQ posterior. QEMU normal 32 MiB sin programa ni recursos EL0; probe 32/64 MiB ReleaseSmall y Debug, conserva pruebas de hitos 01–06.

Resultados de CI pendientes. No se afirma todavía aislamiento entre procesos, ABI de aplicaciones ni seguridad de producción. Véase [ADR-007](adr/0007-ventana-el0.md).
