# NanoOS

**Un sistema operativo mínimo para AArch64, escrito en Zig.**

Inspirado en la filosofía educativa de Nand2Tetris y la sencillez de KolibriOS, NanoOS se construye desde cero, por hitos acumulativos. No hereda un kernel de otro proyecto ni intenta reproducir su interfaz.

## Estado

**Hitos 01, 02 y 03 verificados.** El kernel se compila y arranca en QEMU virt-8.2 con Zig 0.15.2. La [CI #11](https://github.com/Dekeitt/nano-os/actions/runs/52078807550) del commit 39d44b8 valida ELF, BRK/ERET, lectura del DTB, agotamiento y recuperación del PMM, y tres IRQ reales de CNTP vía GICv2 en ReleaseSmall y Debug, con 32 y 64 MiB configurados. Consulta [Actions](../../actions) y la [bitácora](docs/bitacora.md).

| Medición (ReleaseSmall) | Hito 01 | Hito 02 | Hito 03 |
|---|---:|---:|---:|
| Archivo ELF | 8.744 B | 16.888 B | 25.096 B |
| Suma memoria PT_LOAD, incluida pila | 16.897 B | 23.587 B | 36.164 B |
| RAM configurada en la VM | 32 MiB | 32 MiB | 32 y 64 MiB |

En ReleaseSmall el PMM detecta 8192 o 16384 páginas, reserva 267 (incluido 1 MiB para DTB) y recupera respectivamente 7925 o 16117 páginas libres. Los dos bitmaps ocupan 4096 bytes estáticos de BSS. La tabla de vectores ocupa 2048 bytes y cada excepción reserva un frame de 816 bytes en la pila existente. El temporizador funciona a 10 Hz nominales.

Aún no hay MMU, multitarea, modo usuario, almacenamiento persistente ni escritorio. La RAM de la VM no representa la RAM mínima necesaria. El tiempo de arranque y la latencia todavía no se han medido.

## Objetivos de diseño

| Decisión | NanoOS |
|---|---|
| CPU | ARMv8-A, AArch64 (Cortex-A53 emulado al inicio) |
| Lenguaje | Zig 0.15.2, ensamblador ARM solo donde sea imprescindible |
| Kernel | Monolítico mínimo y modular |
| Modo usuario | EL0 aislado; kernel en EL1 (previsto) |
| Memoria | PMM de páginas de 4 KiB implementado; MMU y espacios separados previstos |
| Scheduler | Round Robin preventivo, un núcleo primero (previsto) |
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

El ejecutable se instala en `zig-out/bin/nano.elf`. Salida verificada por CI #11 (ReleaseSmall, 32 MiB, consola serie):

```text
NanoOS 0.1 | AArch64 / Zig
CPU: EL1; BSS: OK
NANO_BOOT_OK
VECTORS: VBAR=0x0000000040100800
EXC: BRK slot=4 ESR=0x00000000f2004e41 ELR=0x0000000040101090 FAR=0x0000000000000000 SPSR=0x00000000600003c5
NANO_EXCEPTION_OK
DTB: size=1048576 ram_regions=1 reserved_regions=1
PMM: total=8192 reserved=267 free=7925 bitmap=2048 capacity=4096
PMM: probe_pages=7925 restored=7925
NANO_PMM_OK
GICv2: timer INTID=30
TIMER: frequency=62500000 Hz, rate=10 Hz
TIMER: IRQ count=3
NANO_TIMER_OK
```

QEMU sigue ejecutándose en espera; utiliza Ctrl+C para terminar. Si quieres comparar con una compilación de depuración:

```sh
zig build -Doptimize=Debug
zig build test -Doptimize=Debug
```

`zig build test` ejecuta tests nativos de DTB/PMM, valida el ELF y arranca QEMU con 32 y 64 MiB. Requiere BRK/ERET, agotamiento y recuperación de todas las páginas libres y al menos tres IRQ de reloj. GitHub Actions ejecuta estas comprobaciones también en Debug. Para probar únicamente los módulos Zig nativos, usa `zig build unit`.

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
  arch/aarch64/exceptions.zig Despacho y prueba BRK
  memory/region.zig          Intervalos físicos y mapa de reservas
  memory/fdt.zig             Lector DTB v17 acotado
  memory/pmm.zig             Asignador de páginas físicas por bitmap
  memory/physical.zig        Integración y prueba del PMM en QEMU
  drivers/pl011.zig           Consola serie MMIO
  drivers/gicv2.zig           Controlador de IRQ
  drivers/generic_timer.zig    Reloj de EL1
tests/
  check_elf.py                Contrato de carga del ELF
  boot_smoke.py               Prueba de arranque, BRK, PMM e IRQ en QEMU
  test_smoke_validator.py     Pruebas del oráculo del host
docs/                         Diseño, decisiones, hitos y bitácora
.github/workflows/ci.yml       Compilación y pruebas de CI
```

## Documentación

- [Arquitectura general](docs/arquitectura.md).
- [Hito 01: arranque AArch64 explicado paso a paso](docs/01-arranque.md).
- [Hito 02: excepciones, GICv2 y temporizador](docs/02-excepciones.md).
- [Hito 03: memoria física, DTB y PMM](docs/03-memoria-fisica.md).
- [Decisión ADR-003: bitmap de memoria física](docs/adr/0003-pmm-bitmap.md).
- [Decisión ADR-002: contexto de excepción y reloj](docs/adr/0002-excepciones-y-timer.md).
- [Hoja de ruta](docs/roadmap.md).
- [Decisión ADR-001: AArch64, Zig y QEMU](docs/adr/0001-aarch64-zig-qemu.md).
- [Bitácora de desarrollo](docs/bitacora.md).

**Advertencia:** este es un kernel experimental para un emulador, no una imagen instalable para Raspberry Pi, Apple Silicon o un teléfono. Antes de portar a una placa física tendremos que conocer el modelo y su cadena de arranque, mapa MMIO, controlador de interrupciones y dispositivos.
