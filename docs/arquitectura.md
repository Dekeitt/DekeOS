# Arquitectura de NanoOS

NanoOS distingue mecanismo (kernel) de política y presentación (programas). El objetivo es que un usuario pueda seguir el flujo completo desde el primer byte ejecutado hasta una aplicación gráfica, sin sacrificar la protección básica.

## Estado del kernel

El hito 01 está verificado. Se incorpora el hito 02: VBAR_EL1, 16 vectores, salvado de contexto de 816 bytes, despacho de BRK e IRQ, GICv2 y reloj CNTP a 10 Hz nominales. La [CI #5](https://github.com/Dekeitt/nano-os/actions/runs/52076818941) verifica esta fase en ReleaseSmall y Debug. Véase [Hito 02](02-excepciones.md). El hito 03 incorpora el PMM y el lector de DTB con memoria RAM y reservas dinámicamente detectadas (reservas estáticas descritas por DTB, no asignaciones dinámicas). [CI #11](https://github.com/Dekeitt/nano-os/actions/runs/52078807550) verifica agotamiento y recuperación de páginas con 32 y 64 MiB en ambos modos. La entrada ELF está en 0x40100000 para dejar 1 MiB al DTB. El [hito 04](04-memoria-virtual.md) activa la MMU de EL1 y cachés: VA 39 bits, PA 32 bits, mapas de 4 KiB y bloques L2 de 2 MiB. W^X y atributos Device/Normal; excluye las reservas. Se separa el ELF normal del ELF de pruebas. El [hito 05](05-heap.md) integra un heap perezoso de objetos pequeños respaldado por PMM y validado contra MMU; [CI #22](https://github.com/Dekeitt/nano-os/actions/runs/52082970348) verifica alineación, agotamiento y recuperación de todos los marcos en ambos modos. El [hito 06](06-multitarea.md) implementa scheduler round robin EL1 de tres entradas: frame de excepción convertido en contexto suspendido, dos páginas contiguas por pila dinámica. [CI #27](https://github.com/Dekeitt/nano-os/actions/runs/52087653043) verifica preempción, conservación de patrones de contexto y recuperación de pilas. El [hito 07](07-modo-usuario.md) verifica un contexto de prueba EL0t con permisos RX/RW-NX, SP_EL0 privado, siete abortos reales, vector 9 para CNTP y retorno controlado EL1 ([CI #32](https://github.com/Dekeitt/nano-os/actions/runs/52090730614)). En el [hito 08](08-syscalls.md) se implementa una ABI experimental SVC #0 con info, write y exit, verificación de todas las hojas del rango y un segundo contexto de prueba ([CI #36](https://github.com/Dekeitt/nano-os/actions/runs/52093087795)). El [hito 09](09-procesos.md) carga un ELF Zig independiente embebido en el probe, con un único proceso activo, páginas de imagen/pila nuevas, exit/aborto y reaper; no se ejecutan archivos externos ni procesos simultáneos ([CI #41](https://github.com/Dekeitt/nano-os/actions/runs/52121878431)). El [hito 10](10-vfs.md) amplía la ABI con open/close/read y write a FD de archivo, RAM disk de raíz plana, descriptor por dueño y cierre al salir/abortar. No hay persistencia ni VFS normal activo todavía ([CI #45](https://github.com/Dekeitt/nano-os/actions/runs/52127796555)).

## Arquitectura futura (no implementada aún en su totalidad)

```mermaid
flowchart TD
    A["Aplicaciones EL0"] --> L["libnano"]
    A --> D["Escritorio EL0: ventanas y composición"]
    L --> S["ABI: SVC 0"]
    D --> S
    subgraph K["Kernel EL1"]
        S --> P["Procesos / scheduler"]
        S --> M["Memoria física y virtual"]
        S --> I["IPC y objetos compartidos"]
        S --> F["VFS"]
        P --> E["Excepciones y temporizador"]
        F --> R["Drivers"]
        E --> R
    end
    R --> H["CPU / RAM / MMIO / dispositivos"]
    M --> H
```

## Principios

1. Un kernel monolítico, modular por archivos; llamadas de función internas directas.
2. Mantener servicios y UI no privilegiados cuando sea posible; sin escritorio dentro del núcleo.
3. Proteger espacios de direcciones: EL0 para aplicaciones, EL1 para el núcleo; no exponer MMIO a aplicaciones sin autorización.
4. Sin POSIX completo por defecto. ABI pequeña basada en descriptores, memoria y mensajes.
5. Evitar asignación dinámica en caminos críticos; estructuras con límites explícitos y errores por agotamiento.
6. Primero un único CPU y un perfil de hardware; ampliar solo después de medir.
7. No confundir mínimo tamaño con rendimiento. Medir bytes cargados, memoria, arranque e IPC.

## Diferencias de ARM respecto a x86

| Concepto | x86-64 | AArch64 |
|---|---|---|
| Privilegio kernel/usuario | Ring 0/3 | EL1/EL0 |
| Llamada al sistema | SYSCALL | SVC mediante vectores de excepción |
| Retorno de excepción | SYSRET o IRET | ERET |
| Tabla de excepciones | IDT | VBAR_EL1 y tabla de vectores |
| Directorio de traducción | CR3 | TTBR0_EL1 / TTBR1_EL1 |
| Memoria | Tablas de páginas | Tablas de traducción, TCR/MAIR/SCTLR |
| Controlador de interrupciones | PIC / APIC | GIC (perfil QEMU inicialmente v2) |
| Espera CPU | HLT | WFI / WFE |

Los registros y mecanismos de la tabla son conceptos de diseño, no declaraciones de funcionalidad presente.

## Memoria física y virtual

- Asignador físico implementado: páginas de 4096 bytes, bitmap doble, regiones de RAM desde el DTB; véase [hito 03](03-memoria-fisica.md).
- Reservar DTB, código, datos, BSS, pila y reservas estáticas; MMIO queda fuera de los intervalos RAM gestionados.
- MMU activa: una raíz TTBR0 compartida, mapa kernel privilegiado y rama temporal L1[3] de usuario, código RX y datos/pila RW/NX. Publicación/retirada de slot con barreras y TLBI antes de recuperar 4 marcos. El código de usuario en probe usa una página RO dedicada del ELF, sin alias escribible. Los espacios de usuario separados por proceso son trabajo futuro.
- Heap EL1: marcos independientes, metadatos intrusivos de 80 B/página, quanta de 16 B, devolución inmediata de páginas vacías. Sin arena inicial, objetos multipágina, uso en IRQ ni concurrencia.
- Proceso hito 09: rama temporal exclusiva de L1[3], 16 hojas de imagen máximo + pila; dos tablas, BSS/pila a cero, RX y RO con alias identidad sellado usando BBM/TLBI; requiere identidad L3 existente. Al terminar se retira la rama, limpia y devuelve todos los marcos.
- VFS hito 10: almacén estático (4 nodos, 512 B por archivo), tabla de 4 FD por proceso, rutas absolutas de una componente, read peek/copy/commit validando RW y AT S1E0W; cierre automático tras exit o aborto. No hay asignaciones PMM/heap ni controlador de disco.
- Syscalls hito 08: plan de hasta dos hojas y 256 bytes para write; autorización del dueño, descriptor, AT S1E0R y alias identidad privilegiado comprobados antes de copiar. IRQ enmascaradas; sin memoria dinámica. El protocolo privado anterior no copia buffers.
- Scheduler EL1: el vector guarda GPR, FP/SIMD, ELR/SPSR y el frame queda en la pila del hilo suspendido. GIC EOI antes de la selección; el retorno ensamblador cambia SP. No guarda registros de sistema no usados por los hilos. Cada pila de trabajador requiere dos páginas contiguas, RW/NX. Canario y rango de frame, no guard page.
- Creación/retirada de hilos, PMM y heap serializados con IRQ enmascaradas; nada de asignación dentro de IRQ. No hay todavía sincronización ni aislamiento entre hilos EL1. La prueba y el proceso ELF solo se ejecutan después de retirar trabajadores, IRQ inferior retorna al mismo frame sin conmutar; el proceso termina por exit o excepción síncrona no SVC.

## ABI experimental y propuesta futura

ABI v1 experimental implementada: info=0, write=1, exit=2, open=3, close=4, read=5 (archivos solo en el dueño ELF). SVC #0, x8 id completo, x0–x5 argumentos y x0 resultado/errno i64. No se asignan aún números definitivos al resto. Propuesta de 15 operaciones futuras: exit, spawn, yield, sleep, wait, map, unmap, open, close, read, write, send, recv, share, info. Propuesta: SVC #0, identificador en x8, argumentos x0–x5, resultado x0, errores documentados. No está congelada; validar permisos, semántica y ciclo de vida de descriptores antes de ampliar la ABI.

## Rendimiento

Las primeras mediciones distinguirán tamaño ELF, suma de `p_filesz`, suma de `p_memsz`, páginas físicas usadas y latencia. El arranque del kernel no incluye el tiempo del host, firmware o emulador. La [CI del hito 01](https://github.com/Dekeitt/nano-os/actions/runs/52020694456) verificó un ELF de 8.744 bytes y PT_LOAD de 16.897 bytes, con 32 MiB de RAM configurada; la CI #5 del hito 02 verifica un ELF de 16.888 bytes y PT_LOAD de 23.587 bytes en ReleaseSmall. El hito 03 verifica 25.096 bytes de ELF y 36.164 bytes PT_LOAD en ReleaseSmall; 267 páginas reservadas (incluye 256 de DTB) y 7925/16117 libres con 32/64 MiB. El [hito 04, CI #17](https://github.com/Dekeitt/nano-os/actions/runs/52081719421) activa cachés y traducción: ELF normal 25.104 B, PT_LOAD 38.832 B en ReleaseSmall, 6 marcos de tablas en ejecución normal y 8 en pruebas (más un marco de alias). El hito 05 conserva 25.104 B de ELF normal y amplía PT_LOAD a 39.024 B (+192 B); sigue usando 6 marcos de tablas, 0 de heap y 7919 libres a 32 MiB. El ELF de pruebas pasa a 29.224 B / 44.932 B y utiliza temporalmente tres marcos de heap antes de devolverlos. El normal aún no tiene clientes de alloc/free, por lo que su tamaño no representa el coste de todas las rutinas. El hito 06 normal mide 25.120 B de ELF y 40.416 B de PT_LOAD (+16 y +1392 B frente al hito 05), conserva 6 tablas y 7919 marcos libres con 32 MiB en ReleaseSmall; no reserva pilas dinámicas. Probe ReleaseSmall 37.504 B / 50.008 B, cuatro marcos adicionales durante la prueba y recuperación exacta. La imagen normal no incluye los bucles ni todas las rutinas sin referencias. El hito 07 normal conserva 25.120 B de ELF y PT_LOAD 40.692 B (+276 B frente a hito 06), 6 tablas y 7919 marcos libres en ReleaseSmall 32 MiB. Probe 49.904 B / 63.904 B y cuatro marcos dinámicos EL0, recuperados después de TLBI. La ruta EL0 completa y el programa de prueba no viven en el ELF normal. El consumo global mínimo, la latencia y el uso máximo de pila siguen sin medirse.


Hito 08: ReleaseSmall normal 25.120 B ELF / 40.692 B PT_LOAD (sin cambio), 7919 marcos libres con 32 MiB. Probe 54.024 B / 67.028 B (+4.120/+3.124 B frente al hito 07), 7909/16101 marcos libres antes y después en 32/64 MiB. No se asigna otro marco para syscalls. El normal excluye el contexto EL0 de prueba y las rutas sin referencias; todavía no representa el coste del kernel con un cargador ELF activo. No hay medidas de tiempo o latencia.


Hito 09: ReleaseSmall normal 25.120 B ELF / 40.860 B PT_LOAD (+168 B), 7919 páginas libres con 32 MiB. Probe 78.616 B / 95.168 B (+24.592/+28.140 B frente a hito 08, incluye imagen ELF independiente); 7903/16095 páginas libres antes/después, 7895/16087 durante proceso (8 marcos: 2 tablas y 6 hojas, 32 KiB). El normal no incluye imagen ni cargador de prueba sin referencias. No se mide la latencia o el tiempo de arranque.


Hito 10: normal ReleaseSmall 25.120 B ELF / 40.860 B PT_LOAD sin cambio; 7919 marcos libres con 32 MiB. Probe 82.712 B / 102.276 B (+4.096/+7.108 B frente a 09), 7901/16093 marcos libres antes/después, 7893/16085 durante proceso. VFS 2192 B estáticos y tabla FD 24 B; cero asignaciones dinámicas del almacén. Ocho marcos recuperados por proceso, cuatro nodos perduran en RAM, cero descriptores al terminar. No se mide latencia.


## Perfil operativo de shell (hito 11, verificado)

Además de los perfiles mínimo y de pruebas existe `nano-shell.elf`. La shell y demo son programas independientes en EL0; PL011 RX/TX, VFS, mapas y reaper siguen en EL1. El rol shell concede tres operaciones acotadas (stdin, list, exec). Solo el catálogo fijo de imágenes embebidas puede ejecutarse: cambiar shell por demo y volver a crear shell usa un único espacio de usuario activo. No hay fork ni IPC. [Detalle](11-shell.md). [CI #49](https://github.com/Dekeitt/nano-os/actions/runs/52129172128): ReleaseSmall 66.120 B ELF / 83.400 B PT_LOAD, 7908/16100 marcos libres tras arranque y cada reaper, siete marcos por shell y seis por demo. Debug 1.387.328 B / 283.244 B; 7859/16051 marcos libres. El perfil mínimo ReleaseSmall conserva exactamente su tamaño y RAM libre.


## Perfil IPC (hito 12, verificado)
Dos ramas privadas desconectables, reanudación por frame completo/SP_EL0 y planificación round robin de dos contextos. Mensajes acotados, receive bloqueante con despertar por mensaje/cierre y grant fijo de una página (RW/NX para A, RO/NX para B). Reaper fuera de IRQ, revocación del grant al primer retiro. La shell sigue siendo secuencial. [Detalle](12-ipc.md). [CI #54](https://github.com/Dekeitt/nano-os/actions/runs/52130668242): IPC ReleaseSmall 57.912 B ELF / 80.220 B PT_LOAD, 13 marcos dinámicos (6 + 6 privados, 1 compartido); 7909/16101 libres antes y después, 7896/16088 durante. Debug 1.398.384 B / 289.420 B, 7858/16050 libres antes y después. Mailboxes 328 B, Slot 1936 B.


## Perfil gráfico (hito 13, verificado)
Superficie XRGB8888 320×240 y primitivas puras, dirty rectangle, backend VirtIO GPU 2D MMIO moderno separado. EL1 posee los 75 marcos del framebuffer más uno de cola DMA; reset confirmado antes de scrub/reaper. Sin interfaz gráfica de usuario ni escritorio todavía; otros perfiles no mapean MMIO VirtIO. [Detalle](13-graficos.md). [CI #58](https://github.com/Dekeitt/nano-os/actions/runs/52132369069): ReleaseSmall 37.408 B ELF / 50.512 B PT_LOAD, 76 marcos (304 KiB) recuperados; 7915/16107 libres antes/después, 7839/16031 durante; Debug 1.334.800 B / 240.044 B, 7868/16060 antes/después, 7792/15984 durante. Cuatro perfiles anteriores sin crecimiento ReleaseSmall; siete tablas MMU en gráfico frente a seis mínimo. Captura QMP verificada en docs/capturas/hito-13-qemu.png.

## Perfil escritorio (hito 14, verificado)
ELF compositor en EL0, dos ventanas internas y cursor. EL1 solo valida y
rasteriza lotes, presenta y espera por entrada VirtIO; 78 páginas DMA
(75 framebuffer + 3 colas), sin mappings de hardware para EL0. Plan de
repintado en rectángulo sucio, no segundo framebuffer. [Detalle](14-ventanas.md).
[CI #63](https://github.com/Dekeitt/nano-os/actions/runs/52134404787):
ReleaseSmall 62.016 B ELF / 79.876 B PT_LOAD, 7908/16100 marcos libres
antes/después, 7824/16016 durante; Debug 1.479.008 B / 329.500 B,
7847/16039 antes/después, 7763/15955 durante. 78 DMA + 6 proceso = 336 KiB dinámicos.
28 capturas QMP exactas; kernel mínimo y otros perfiles ReleaseSmall sin cambio.

## Perfil aplicaciones (hito 15, verificado)
Cuatro ELF: compositor, editor, calculadora y explorador aislados. IPC
estrella con tres pares de mailboxes existentes; mensajes de vista de
64 B, teclas de 2 B, permisos por rol. Compositor exclusivo de GPU y
entrada; VFS temporal del editor y explorador con permisos distintos;
conmutación por frame y preempción por tick, reaper individual.
[Detalle](15-aplicaciones.md).

[CI #69](https://github.com/Dekeitt/nano-os/actions/runs/52136776310):
ReleaseSmall 111.216 B ELF / 138.204 B PT_LOAD, Debug 1.554.864 B /
395.068 B. 25 marcos privados (7 compositor y 6 por cliente), 78 DMA;
103 páginas (412 KiB) recuperadas. Mailboxes estáticos 984 B.
ReleaseSmall 7894/16086 páginas libres antes/después, 7791/15983 durante;
Debug 7830/16022 libres antes/después, 7727/15919 durante.
80 capturas exactas y cuatro abortos MMIO del cliente calculadora;
compositor, editor y explorador salen con status 0 y sin handles abiertos.

## Perfil almacenamiento (hito 16, experimental)
Controlador VirtIO Block moderno con un sector en vuelo y página DMA.
FAT16 superfloppy y VFS de raíz plana 8.3, shell ELF; lectura fragmentada
y escritura limitada a archivo preasignado de un clúster con FLUSH.
Persistencia tras reinicio, montaje corrupto rechazado y RO verificados
sobre imágenes desechables en [CI #74](https://github.com/Dekeitt/nano-os/actions/runs/52158909553). ReleaseSmall 57.920 B ELF /
80.028 B PT_LOAD; Debug 1.435.944 B / 305.932 B.
Una página DMA más seis páginas privadas del proceso (28 KiB) recuperadas.
No integración con apps, no garantía transaccional ante corte de energía.
[Detalle](16-persistencia.md).

## Perfil gráfico persistente (H17b)

Coordinador de cuatro ELF con backend FAT16 cacheado; roles y
descriptores privados, SVC de archivo resuelta en coordinador EL1 con
rama activa y IRQ enmascaradas. Una página DMA de bloque adicional,
sin mapear EL0. Nota ASCII fija de 16 B; RMW + FLUSH.
[CI #79](https://github.com/Dekeitt/nano-os/actions/runs/52169265289): 115.312 B ELF / 143.472 B PT_LOAD Small; 104 páginas dinámicas
recuperadas. 8 MiB con 1645 libres durante la sesión. Guardado y
reinicio, RO, FAT corrupta y reaper selectivo verificados.
[Detalle](17b-integracion.md).

### Entrada IRQ (H18)

DTB antes de MMU → GICv2 SPI teclado/ratón → ACK de VirtIO y EOI en
vector EL1/EL0 → consumidor en coordinador con IRQ enmascaradas. WFI
tras comprobar colas vacías evita carrera de despertar; el reloj de
10 Hz sigue activo, sin sondeo de colas en los ticks exclusivos. Solo
perfil persistente; modo A/B de compilación permite referencia. 104
páginas dinámicas como antes. [Resultados H18](18-input-irq.md).
