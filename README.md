# NanoOS

**Un sistema operativo mínimo para AArch64, escrito en Zig.**

Inspirado en la filosofía educativa de Nand2Tetris y la sencillez de KolibriOS, NanoOS se construye desde cero, por hitos acumulativos. No hereda un kernel de otro proyecto ni intenta reproducir su interfaz.

## Estado

**Hitos 01 y 02 verificados.** El kernel se compila y arranca en QEMU virt-8.2 con Zig 0.15.2. La [CI #5](https://github.com/Dekeitt/nano-os/actions/runs/52076818941) del commit 96c1058 pasa la validación ELF, la excepción BRK controlada, la comprobación de registros tras ERET y tres IRQ reales de CNTP vía GICv2, tanto en ReleaseSmall como en Debug. Consulta [Actions](../../actions) y la [bitácora](docs/bitacora.md).

| Medición (ReleaseSmall) | Hito 01 (CI #2) | Hito 02 (CI #5) |
|---|---:|---:|
| Archivo ELF | 8.744 bytes | 16.888 bytes |
| Memoria total de segmentos PT_LOAD, incluida pila | 16.897 bytes | 23.587 bytes |
| RAM configurada en la VM | 32 MiB | 32 MiB |

La tabla de vectores ocupa 2048 bytes y cada excepción reserva un frame de 816 bytes en la pila existente. El temporizador está configurado a 10 Hz nominales. Aún no hay MMU, multitarea, modo usuario, almacenamiento persistente ni escritorio. La RAM de la VM no representa la RAM mínima necesaria. El tiempo de arranque y la precisión/latencia del reloj todavía no se han medido.

## Objetivos de diseño

| Decisión | NanoOS |
|---|---|
| CPU | ARMv8-A, AArch64 (Cortex-A53 emulado al inicio) |
| Lenguaje | Zig 0.15.2, ensamblador ARM solo donde sea imprescindible |
| Kernel | Monolítico mínimo y modular |
| Modo usuario | EL0 aislado; kernel en EL1 (previsto) |
| Memoria | Bitmap de páginas de 4 KiB, MMU y espacios separados (previsto) |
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

El ejecutable se instala en `zig-out/bin/nano.elf`. Salida verificada por CI #5 (ReleaseSmall, consola serie):

```text
NanoOS 0.1 | AArch64 / Zig
CPU: EL1; BSS: OK
NANO_BOOT_OK
VECTORS: VBAR=0x0000000040080800
EXC: BRK slot=4 ESR=0x00000000f2004e41 ELR=0x0000000040081090 FAR=0x0000000000000000 SPSR=0x00000000600003c5
NANO_EXCEPTION_OK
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

`zig build test` valida el ELF y ejecuta QEMU durante 5 segundos; requiere el arranque, diagnóstico BRK/ERET y al menos tres IRQ del temporizador. GitHub Actions ejecuta estas comprobaciones también en modo Debug.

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
  drivers/pl011.zig           Consola serie MMIO
  drivers/gicv2.zig           Controlador de IRQ
  drivers/generic_timer.zig    Reloj de EL1
tests/
  check_elf.py                Contrato de carga del ELF
  boot_smoke.py               Prueba de arranque, BRK e IRQ en QEMU
  test_smoke_validator.py     Pruebas del oráculo del host
docs/                         Diseño, decisiones, hitos y bitácora
.github/workflows/ci.yml       Compilación y pruebas de CI
```

## Documentación

- [Arquitectura general](docs/arquitectura.md).
- [Hito 01: arranque AArch64 explicado paso a paso](docs/01-arranque.md).
- [Hito 02: excepciones, GICv2 y temporizador](docs/02-excepciones.md).
- [Decisión ADR-002: contexto de excepción y reloj](docs/adr/0002-excepciones-y-timer.md).
- [Hoja de ruta](docs/roadmap.md).
- [Decisión ADR-001: AArch64, Zig y QEMU](docs/adr/0001-aarch64-zig-qemu.md).
- [Bitácora de desarrollo](docs/bitacora.md).

**Advertencia:** este es un kernel experimental para un emulador, no una imagen instalable para Raspberry Pi, Apple Silicon o un teléfono. Antes de portar a una placa física tendremos que conocer el modelo y su cadena de arranque, mapa MMIO, controlador de interrupciones y dispositivos.
