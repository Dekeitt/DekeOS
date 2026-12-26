# NanoOS

**Un sistema operativo mínimo para AArch64, escrito en Zig.**

Inspirado en la filosofía educativa de Nand2Tetris y la sencillez de KolibriOS, NanoOS se construye desde cero, por hitos acumulativos. No hereda un kernel de otro proyecto ni intenta reproducir su interfaz.

## Estado

Hito 01: primer kernel bare-metal para QEMU. El código de arranque, la consola serie, la validación del ELF y la prueba de humo están implementados. La primera CI verificó la compilación y el ELF; una dependencia de ROM de la tarjeta de red predeterminada de QEMU impidió el arranque. Se desactiva la red hasta que se implemente su driver y se repite la prueba. La prueba de arranque requiere Zig y QEMU; consulta [Actions](../../actions) para comprobar el resultado, y la [bitácora](docs/bitacora.md) para el estado y las limitaciones. Aún no hay MMU, multitarea, modo usuario, almacenamiento persistente ni escritorio.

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

El ejecutable se instala en `zig-out/bin/nano.elf`. Salida esperada (protocolo de la prueba, no una captura de ejecución):

```text
NanoOS 0.1 | AArch64 / Zig
CPU: EL1; BSS: OK
NANO_BOOT_OK
```

QEMU sigue ejecutándose en espera; utiliza Ctrl+C para terminar. Si quieres comparar con una compilación de depuración:

```sh
zig build -Doptimize=Debug
zig build test
```

`zig build test` valida el ELF y ejecuta QEMU durante 5 segundos; requiere todos los marcadores de arranque. GitHub Actions ejecuta estas comprobaciones.

## Estructura inicial

```text
build.zig
src/
  kernel.zig                 Punto de entrada Zig
  arch/aarch64/boot.S          Preparación de pila, BSS y CPU
  arch/aarch64/linker.ld       Distribución del ELF
  drivers/pl011.zig           Consola serie MMIO
tests/
  check_elf.py                Contrato de carga del ELF
  boot_smoke.py               Prueba de arranque QEMU
docs/                         Diseño, decisiones, hitos y bitácora
.github/workflows/ci.yml       Compilación y pruebas de CI
```

## Documentación

- [Arquitectura general](docs/arquitectura.md).
- [Hito 01: arranque AArch64 explicado paso a paso](docs/01-arranque.md).
- [Hoja de ruta](docs/roadmap.md).
- [Decisión ADR-001: AArch64, Zig y QEMU](docs/adr/0001-aarch64-zig-qemu.md).
- [Bitácora de desarrollo](docs/bitacora.md).

**Advertencia:** este es un kernel experimental para un emulador, no una imagen instalable para Raspberry Pi, Apple Silicon o un teléfono. Antes de portar a una placa física tendremos que conocer el modelo y su cadena de arranque, mapa MMIO, controlador de interrupciones y dispositivos.
