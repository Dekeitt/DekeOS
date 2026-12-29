# Hito 04 — Memoria virtual y protección

> Desde el [hito 35](37-user-window.md), las aplicaciones viven en `TTBR1`, a partir de
> `0xfffffffffe000000`, con una tabla por proceso. Lo que sigue describe el diseño original.

## Por qué una MMU

El PMM decide qué marcos físicos están disponibles. La MMU (hardware) traduce una dirección virtual de CPU a una dirección física y aplica permisos y atributos de memoria. El kernel construye las tablas que consulta la MMU. No hay todavía procesos ni EL0 aislado: existe un único espacio de direcciones EL1.

~~~mermaid
flowchart TD
    A["CPU: dirección virtual"] --> B["MMU / TLB"]
    B --> C["TTBR0_EL1: tabla nivel 1"]
    C --> D["Nivel 2: bloque 2 MiB o tabla"]
    D --> E["Nivel 3: página 4 KiB"]
    D --> F["Marco físico + permisos"]
    E --> F
    F --> G["RAM normal o periférico Device"]
    B --> H["Fallo de traducción o permiso"]
    H --> I["Vectores EL1: diagnóstico"]
~~~

## Formato de traducción

Granularidad 4 KiB, 39 bits de VA (0 a 512 GiB exclusivos en TTBR0), 32 bits de PA para el perfil QEMU. Tabla con 512 entradas de 8 bytes; una tabla ocupa exactamente un marco PMM. Bits de VA usados:

| Campo | Bits | Significado |
|---|---|---|
| L1 | 38:30 | Índice (cobertura 1 GiB) |
| L2 | 29:21 | Índice (bloque 2 MiB o puntero a L3) |
| L3 | 20:12 | Índice (página 4 KiB) |
| Offset | 11:0 | Byte de página |

Un bloque L2 usa el desplazamiento de 21 bits. No usamos bloques de 1 GiB ni TTBR1. No hay ASID por proceso, cambios de tabla activos ni traducción de etapa 2.

## Política de mapeo inicial

| Región | Permisos EL1 | Tipo |
|---|---|---|
| .text (incluye vectores) | R-X | Normal WB/WA |
| .rodata | R-- | Normal WB/WA |
| .data, BSS, pila | RW- | Normal WB/WA |
| RAM no reservada (libre o asignada) | RW- | Normal WB/WA |
| GICD, GICC, PL011 (páginas utilizadas) | RW- | Device-nGnRnE |
| DTB, huecos y demás reservas | sin traducción | — |
| Alias de prueba (solo ELF de pruebas) | R-- | Normal WB/WA |

Se establece UXN en todas las hojas y AP no autoriza EL0. Las fronteras de texto, rodata y datos proceden del linker y están alineadas a 4 KiB. Las reservas externas DTB que se solapen con el kernel o sus páginas MMIO causan rechazo; todas las restantes se excluyen conservadoramente, también si eran no-map. Se conserva el DTB físico reservado pero no mapeado: todavía no se libera ni se reinterpreta con la MMU activa.

Las páginas RAM no reservadas se mapean por identidad, utilizando bloques L2 solo cuando los 512 marcos contiguos están disponibles para la misma política. Las tablas asignadas por PMM heredan esa identidad RW/NX. Los periféricos solo se mapean en las páginas requeridas del perfil QEMU; no se mapea toda la ventana de dispositivos.

## Activación

1. Verificar EL1 (arranque), IRQ enmascaradas, soporte de granulado de 4 KiB y SCTLR inicial con M/C/I desactivados.
2. Obtener y limpiar marcos PMM para la raíz y tablas descendientes. No instalar una entrada que sobrescriba otra.
3. Programar MAIR_EL1 (0x00 Device-nGnRnE y 0xff Normal WB/WA), TCR_EL1 (T0SZ=25, TG0=4KiB, caminatas cacheables e Inner Shareable, EPD1=1, IPS=0), TTBR0_EL1 y TTBR1_EL1=0.
4. Barreras DSB/ISB, invalidación TLBI VMALLE1 y de caché de instrucciones; establecer M, C, I y WXN en SCTLR_EL1 preservando los demás bits. Esto asume el estado de reset del perfil de QEMU, no es una receta para cambiar una MMU ya activa ni firmware con cachés sucias.
5. Leer los registros y verificar traducciones con AT S1E1R/PAR_EL1. Probar que el DTB no tiene traducción.

El código que activa la MMU, su retorno, la pila y las tablas están mapeados por identidad. Las funciones de construcción se limitan a antes de activar la MMU; en caso de fallo previo se devuelven las tablas en orden inverso. Tras activar, un fallo es fatal, no libera páginas de una tabla activa. La capacidad de 96 marcos de tabla es un límite explícito y no equivale a reservación física: se asignan solo los usados.

## Prueba de traducción y de permisos

El ELF de pruebas reserva un marco, lo mapea por identidad RW/NX y crea un alias RO/NX en 0x80000000. Escribe un patrón por la identidad y lo lee a través del alias, comprueba el PA con PAR_EL1 y prueba un STR deliberado al alias protegido. Otro STR prueba una constante real en .rodata: tras ambos, el valor debe quedar intacto.

El manejador acepta únicamente Data Abort desde EL1h (EC=0x25), fallo de permiso L3 (DFSC=0x0f), escritura WnR, FAR objetivo, ELR de la instrucción exacta, IL y estado esperado. Avanza ELR cuatro bytes y ERET. Otros fallos son fatales. La prueba no equivale a aislamiento de procesos ni verifica ejecución NX con una excepción de instrucción; comprueba el descriptor, WXN y la protección de escritura real.

## Camino normal y pruebas

- zig build / zig build run: nano.elf normal, sin BRK deliberado, agotamiento del PMM, alias ni fallo deliberado. No espera tres ticks antes de entrar al bucle WFI; mantiene reloj e IRQ.
- zig build test: ELF separado nano-probe.elf, ejecuta las pruebas anteriores más las de MMU con 32/64 MiB. También prueba el ELF normal con 32 MiB.
- zig build unit: pruebas nativas del constructor de tablas, DTB y PMM. Sin QEMU.
- zig build check: valida el ELF normal sin QEMU.

Se mantiene comprobación de límites, atributos y registros en el arranque normal. La separación evita el coste de autopruebas sin perder cobertura; no se afirma una reducción de tiempo medida. Los resultados de CI se registran en la bitácora. La liberación del DTB se pospone hasta disponer de una política de vida de los datos de hardware, pues todavía se necesitará en etapas de drivers y posible portabilidad.

## Resultados verificados

[CI #17](https://github.com/Dekeitt/nano-os/actions/runs/52081719421), commit 0c4f18e, Zig 0.15.2 y QEMU 8.2.2: 14 pruebas Python, 7 Zig y 17/17 pasos en ReleaseSmall y Debug. Se validan ambos ELF y seis arranques (normal 32 MiB y pruebas 32/64 MiB en cada modo).

| Modo | ELF | Memoria PT_LOAD | Tablas PMM | Marco de prueba |
|---|---:|---:|---:|---:|
| ReleaseSmall normal | 25.104 B | 38.832 B | 6 (24 KiB) | 0 |
| ReleaseSmall pruebas | 25.128 B | 41.112 B | 8 (32 KiB) | 1 (4 KiB) |
| Debug normal | 1.227.336 B | 187.580 B | 6 (24 KiB) | 0 |
| Debug pruebas | 1.241.104 B | 194.860 B | 8 (32 KiB) | 1 (4 KiB) |

| Modo | RAM | Páginas libres antes de MMU | Bloques L2 | Hojas L3 | Libres después de MMU |
|---|---:|---:|---:|---:|---:|
| ReleaseSmall normal | 32 MiB | 7925 | 15 | 259 | 7919 |
| ReleaseSmall pruebas | 32 MiB | 7925 | 15 | 260 | 7916 |
| ReleaseSmall pruebas | 64 MiB | 16117 | 31 | 260 | 16108 |
| Debug normal | 32 MiB | 7889 | 15 | 259 | 7883 |
| Debug pruebas | 32 MiB | 7887 | 15 | 260 | 7878 |
| Debug pruebas | 64 MiB | 16079 | 31 | 260 | 16070 |

ReleaseSmall normal: 267 marcos reservados por el PMM, de los que 256 corresponden al DTB (1 MiB) y 11 (44 KiB) al prefijo del kernel; 6 marcos de tablas adicionales (24 KiB). El kernel y las tablas, descontando el DTB, ocupan 68 KiB en páginas físicas contabilizadas, no una medición de RAM mínima del sistema. El ELF normal aumenta solo 8 B respecto al hito 03; PT_LOAD crece 2668 B y las tablas se asignan por PMM fuera de PT_LOAD.

Salida real del ELF de pruebas ReleaseSmall, 32 MiB (extracto de CI #17):

~~~text
MMU: layout text=0x0000000040100000 rodata=0x0000000040104000 data=0x0000000040105000 end=0x000000004010b000
MMU: root=0x000000004010c000 tables=8 pages=260 blocks=15 scratch=1 free=7916
MMU: SCTLR=0x0000000000cd183d TCR=0x00000000b5993519 MAIR=0x000000000000ff00 TTBR0=0x000000004010c000
NANO_MMU_READY
MMU: alias=0x0000000080000000 physical=0x000000004010b000 PAR=0xff0000004010bb80
EXC: DATA_ABORT slot=4 ESR=0x000000009600004f ELR=0x000000004010116c FAR=0x0000000080000000 SPSR=0x00000000600003c5
EXC: DATA_ABORT slot=4 ESR=0x000000009600004f ELR=0x000000004010116c FAR=0x0000000040104000 SPSR=0x00000000800003c5
MMU: rodata=0x0000000040104000 unchanged
NANO_MMU_OK
~~~

El oráculo comprueba TTBR0, TCR, MAIR, bits M/C/I/WXN, cuenta de marcos, cobertura, PAR y ambos síndromes FAR/ELR. Tras esto se observan 3 IRQ de CNTP y NANO_TIMER_OK. El resultado normal es NANO_IDLE_READY sin autopruebas.

## Referencias

- [Arm: Learn the architecture — Memory management](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/Learn%20the%20Architecture/LearnTheArchitecture-MemoryManagement-101811_0100_00_en.pdf).
- [ADR-004: traducción AArch64 y permisos](adr/0004-mmu-y-proteccion.md).

> Evolución posterior: [Hito 07](07-modo-usuario.md) añade una rama temporal EL0 en un slot L1 antes inválido, con construcción desconectada, barreras y TLBI antes de retirar/liberar. No convierte el constructor offline de este hito en un VMM general.

> Evolución posterior: [Hito 29](29-context-switch.md) reduce la VA a 32 bits y da a cada proceso raíz L1 y ASID propios.
