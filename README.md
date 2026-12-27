# NanoOS

**Un sistema operativo mínimo para AArch64, escrito en Zig.**

Inspirado en la filosofía educativa de Nand2Tetris y la sencillez de KolibriOS, NanoOS se construye desde cero, por hitos acumulativos. No hereda un kernel de otro proyecto ni intenta reproducir su interfaz.

## Estado

**Hitos 01–08 verificados.** [CI #36](https://github.com/Dekeitt/nano-os/actions/runs/52093087795) pasa 28 pruebas Python, 29 Zig y seis arranques QEMU. El kernel arranca en QEMU virt-8.2 con Zig 0.15.2; tiene PMM, MMU de EL1, cachés habilitadas, permisos de páginas, heap del kernel, reloj con IRQ, multitarea preventiva EL1, ejecución controlada en EL0 y ABI experimental SVC. En cada probe se verifican siete abortos esperados de protección EL0, dos IRQ de usuario, 29 SVC públicas (8 retornos correctos, 20 errores esperados, exit 42), 55 bytes exactos y recuperación de cuatro marcos. Consulta [Actions](../../actions) y [bitácora](docs/bitacora.md).

| Medición (ReleaseSmall) | Hito 01 | Hito 02 | Hito 03 | Hito 04 normal | Hito 05 normal | Hito 06 normal | Hito 07 normal (CI #32) | Hito 08 normal (CI #36) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Archivo ELF | 8.744 B | 16.888 B | 25.096 B | 25.104 B | 25.104 B | 25.120 B | 25.120 B | 25.120 B |
| Suma memoria PT_LOAD, incluida pila | 16.897 B | 23.587 B | 36.164 B | 38.832 B | 39.024 B | 40.416 B | 40.692 B | 40.692 B |
| RAM configurada en la VM | 32 MiB | 32 MiB | 32/64 MiB | 32/64 MiB en pruebas; 32 MiB normal | 32/64 MiB en pruebas; 32 MiB normal | 32/64 MiB en pruebas; 32 MiB normal | 32/64 MiB en pruebas; 32 MiB normal | 32/64 MiB en pruebas; 32 MiB normal |

El arranque normal usa seis páginas PMM de tablas (24 KiB); el ELF de pruebas usa ocho (32 KiB) y un marco de prueba adicional (4 KiB). El DTB de 1 MiB continúa reservado pero sin traducción. Los bitmaps ocupan 4096 bytes estáticos de BSS. La tabla de vectores ocupa 2048 bytes y cada excepción reserva un frame de 816 bytes. El temporizador funciona a 10 Hz nominales.

El heap reserva páginas de forma perezosa: 0 marcos iniciales, cabecera de 80 B por página usada, granularidad de 16 B y máximo de 4016 B por objeto con alineación de 16 B. Se verifican seis arranques y recuperación exacta de memoria. El ELF normal todavía no tiene clientes del heap; las autopruebas viven en el ELF separado.

Scheduler round robin uniprocesador: tabla fija de tres entradas, un hilo boot y hasta dos trabajadores de EL1, pila contigua de dos marcos (8 KiB) por trabajador. Se restauran frames por dirección tras finalizar EOI del GIC, sin asignar memoria en IRQ. Normal: un único hilo boot, 0 páginas dinámicas de pila. Probe: dos hilos, seis cambios, dos quanta por trabajador, contabilidad de las cuatro páginas restaurada; después se ejecuta la prueba EL0.

EL0: rama temporal L1[3] con código RO/X, datos y pila RW/NX; tres hojas, huecos inválidos, cuatro marcos dinámicos (2 tablas + 2 datos), todos recuperados después de TLBI. Siete abortos reales desde EL0, IRQ del reloj en EL0, regreso controlado a EL1 y otra IRQ posterior. Solo el probe contiene ambos programas originales, el protocolo SVC privado y la ruta SVC experimental probada; el normal no asigna la ventana.

ABI experimental v1: SVC #0, info/write/exit, validación de rangos completos y traducciones EL0, copia acotada a 256 B, UART cruda con progreso parcial/EAGAIN y salida controlada. Segundo programa EL0 en el probe y plataforma uniprocesador; no cambia el protocolo privado anterior. Probe ReleaseSmall: 54.024 B ELF, 67.028 B PT_LOAD; 7909/16101 páginas libres con 32/64 MiB, antes y después del contexto. Normal: 25.120 B ELF / 40.692 B PT_LOAD, sin crecimiento frente al hito 07 (no incluye las rutas sin referencias). Resultados: [hito 08](docs/08-syscalls.md).

Aún no hay asignaciones de heap multipágina, múltiples espacios de usuario, ABI estable, procesos, sincronización entre hilos, almacenamiento persistente ni escritorio. La RAM de la VM no representa la RAM mínima necesaria. El tiempo de arranque y la latencia todavía no se han medido.

## Objetivos de diseño

| Decisión | NanoOS |
|---|---|
| CPU | ARMv8-A, AArch64 (Cortex-A53 emulado al inicio) |
| Lenguaje | Zig 0.15.2, ensamblador ARM solo donde sea imprescindible |
| Kernel | Monolítico mínimo y modular |
| Modo usuario | EL0t controlado verificado; kernel EL1; aislamiento entre procesos previsto |
| Memoria | PMM de 4 KiB, MMU EL1, páginas protegidas y heap de objetos pequeños implementados; espacios separados previstos |
| Scheduler | Round Robin preventivo EL1 verificado, un núcleo y tabla fija inicial |
| Ejecutables | ELF64 estático (previsto para aplicaciones) |
| GUI | Gestor de escritorio separado en EL0 (previsto) |
| Plataforma inicial | QEMU `virt-8.2`, sin firmware externo |
| Licencia | MIT |

Metas, **no mediciones ni promesas**: kernel cargable menor de 128 KiB; sistema básico menor de 1 MiB sin firmware; escritorio básico con 16–32 MiB de RAM; API pequeña y arranque rápido. Mediremos cada una cuando el alcance correspondiente exista. El tamaño del ELF con metadatos de depuración no equivale al tamaño cargado en RAM.

## Compilar y ejecutar

Instala [Zig 0.15.2](https://ziglang.org/download/), [QEMU](https://www.qemu.org/download/) con emulación AArch64 (8.2 o posterior con perfil `virt-8.2`), y Python 3. En Ubuntu 24.04, QEMU está en el paquete `qemu-system-arm`.

```sh
git clone https://github.com/Dekeitt/nano-os.git
cd nano-os
zig version
zig build
zig build check
zig build run
```

El ejecutable normal se instala en `zig-out/bin/nano.elf`. Activa la MMU y el reloj, pero no agota el PMM ni provoca excepciones deliberadas. La consola muestra `NANO_BOOT_OK`, `NANO_PMM_READY`, `NANO_MMU_READY`, `NANO_HEAP_READY`, `NANO_SCHED_READY` y `NANO_IDLE_READY`. Para ejecutar las autopruebas completas:

```sh
zig build test --summary all
```

El build genera un ELF separado de pruebas, `nano-probe.elf`, con BRK/ERET, agotamiento y recuperación del PMM, prueba de alias, dos Data Abort esperados, pruebas de heap (incluido agotamiento), preempción de dos hilos mediante al menos seis IRQ reales y ejecución controlada en EL0 con siete abortos, una IRQ de usuario, prueba SVC pública con otra IRQ EL0 y una posterior al regreso y retirada. Véanse [Hito 04](docs/04-memoria-virtual.md), [Hito 05](docs/05-heap.md), [Hito 06](docs/06-multitarea.md) y [Hito 07](docs/07-modo-usuario.md) para salida y mediciones verificadas. En el arranque normal no se crean hilos de prueba ni ventana EL0.

QEMU sigue ejecutándose en espera; utiliza Ctrl+C para terminar. Si quieres comparar con una compilación de depuración:

```sh
zig build -Doptimize=Debug
zig build test -Doptimize=Debug
```

`zig build test` ejecuta pruebas nativas DTB/PMM/paging/heap/scheduler/protocolo EL0/ABI/plan de buffers, valida ambos ELF, arranca el normal con 32 MiB y el de pruebas con 32 y 64 MiB. GitHub Actions repite en ReleaseSmall y Debug. Para probar únicamente los módulos Zig nativos, usa `zig build unit`.

## Estructura inicial

```text
build.zig
src/
  kernel.zig                 Punto de entrada Zig
  arch/aarch64/boot.S          Preparación de pila, BSS y CPU
  arch/aarch64/linker.ld       Distribución del ELF
  arch/aarch64/cpu.S          Operaciones privilegiadas
  arch/aarch64/cpu.zig        Interfaz Zig con CPU
  arch/aarch64/vectors.S      Tabla y contexto de excepción
  arch/aarch64/exceptions.zig Despacho, BRK, Data Abort e IRQ
  arch/aarch64/context.zig    Formato compartido del frame
  arch/aarch64/scheduler_probe.S  Bucles CPU-bound de autoprueba
  arch/aarch64/user_probe.S   Puente EL1/EL0 y página de código de prueba
  memory/region.zig          Intervalos físicos y mapa de reservas
  memory/fdt.zig             Lector DTB v17 acotado
  memory/pmm.zig             Asignador de páginas físicas por bitmap
  memory/physical.zig        Integración y prueba del PMM en QEMU
  memory/paging.zig          Constructor offline de tablas AArch64 y rama EL0
  memory/virtual.zig         Mapeo, activación y verificación de MMU
  memory/heap.zig            Heap de objetos pequeños por bitmaps
  memory/kernel_heap.zig     Integración con PMM/MMU y pruebas
  scheduler/table.zig        Política Round Robin y pruebas host
  scheduler/kernel.zig       Integración de pilas PMM y cambio de contexto
  scheduler/probe.zig        Prueba de preempción y recuperación
  user/protocol.zig          Validador puro de abortos/SVC privado
  user/probe.zig             Mapeo, ejecución EL0, IRQ y recuperación
  syscall/abi.zig           Dispatcher puro y errores experimentales
  syscall/range.zig         Plan acotado de hojas usuario
  syscall/kernel.zig        Validación MMU y backend de syscalls
  drivers/pl011.zig           Consola serie MMIO
  drivers/gicv2.zig           Controlador de IRQ
  drivers/generic_timer.zig    Reloj de EL1
tests/
  check_elf.py                Contrato de carga del ELF
  boot_smoke.py               Pruebas de arranque, MMU, heap, scheduler, EL0, excepciones, PMM e IRQ
  test_smoke_validator.py     Pruebas del oráculo del host
docs/                         Diseño, decisiones, hitos y bitácora
.github/workflows/ci.yml       Compilación y pruebas de CI
```

## Documentación

- [Arquitectura general](docs/arquitectura.md).
- [Hito 01: arranque AArch64 explicado paso a paso](docs/01-arranque.md).
- [Hito 02: excepciones, GICv2 y temporizador](docs/02-excepciones.md).
- [Hito 03: memoria física, DTB y PMM](docs/03-memoria-fisica.md).
- [Hito 04: memoria virtual y MMU](docs/04-memoria-virtual.md).
- [Hito 05: heap del kernel](docs/05-heap.md).
- [Hito 06: multitarea preventiva EL1](docs/06-multitarea.md).
- [Hito 07: primer programa aislado en EL0](docs/07-modo-usuario.md).
- [Hito 08: syscalls y copia segura de buffers](docs/08-syscalls.md).
- [Decisión ADR-008: ABI experimental SVC](docs/adr/0008-abi-svc.md).
- [Decisión ADR-007: rama EL0 temporal](docs/adr/0007-ventana-el0.md).
- [Decisión ADR-006: scheduler mediante intercambio de frame](docs/adr/0006-scheduler-el1.md).
- [Decisión ADR-005: heap por páginas](docs/adr/0005-heap-por-paginas.md).
- [Decisión ADR-004: traducción AArch64 y permisos](docs/adr/0004-mmu-y-proteccion.md).
- [Decisión ADR-003: bitmap de memoria física](docs/adr/0003-pmm-bitmap.md).
- [Decisión ADR-002: contexto de excepción y reloj](docs/adr/0002-excepciones-y-timer.md).
- [Hoja de ruta](docs/roadmap.md).
- [Decisión ADR-001: AArch64, Zig y QEMU](docs/adr/0001-aarch64-zig-qemu.md).
- [Bitácora de desarrollo](docs/bitacora.md).

**Advertencia:** este es un kernel experimental para un emulador, no una imagen instalable para Raspberry Pi, Apple Silicon o un teléfono. Antes de portar a una placa física tendremos que conocer el modelo y su cadena de arranque, mapa MMIO, controlador de interrupciones y dispositivos.
