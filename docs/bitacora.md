# Bitácora de desarrollo

## 2026-12-26 — Inicio de NanoOS

- Se crea el repositorio y se fija AArch64 + Zig siguiendo la decisión del usuario.
- Se establece el perfil inicial QEMU virt-8.2 y el arranque directo de ELF.
- Se incorpora la primera versión del código: entrada en ensamblador, enlace físico, inicialización de UART y marcador de arranque.
- Se añaden validación estructural de ELF y prueba de arranque automatizada.
- Se documentan arquitectura, hoja de ruta, fuentes y decisiones.
- En el entorno de creación no están disponibles los binarios de Zig o QEMU; las pruebas nativas del kernel dependen de CI. No se comunica el arranque como comprobado hasta observar los resultados.

Próximo paso: verificar la CI y, una vez superado el primer hito, implementar vectores de excepción AArch64 y temporizador.

### CI #1: compilación correcta; emulador bloqueado

- [Ejecución 52020538467](https://github.com/Dekeitt/nano-os/actions/runs/52020538467), commit `87af256`.
- Zig 0.15.2 y QEMU 8.2.2 instalados; SHA-256 del compilador correcto.
- `zig build` pasa. `check_elf.py` pasa: entry=0x40080000, archivo=8744 bytes, memoria PT_LOAD=16897 bytes (incluye la pila).
- QEMU sale con código 1 antes de ejecutar el kernel: no se encuentra la ROM `efi-virtio.rom` del dispositivo de red predeterminado. No es un fallo probado del código del núcleo.
- Corrección: pasar `-nic none` tanto en arranque interactivo como en la prueba de humo, evitando un dispositivo que todavía no necesitamos. La nueva ejecución deberá verificar el arranque.

### CI #2: primer arranque verificado

- [Ejecución 52020694456](https://github.com/Dekeitt/nano-os/actions/runs/52020694456), commit `2dd5546`.
- Resultado: **success** en compilación, comprobación ELF y arranque QEMU.
- Tamaño del ELF: 8.744 bytes. Memoria PT_LOAD: 16.897 bytes, incluida pila (16 KiB). La VM configura 32 MiB; no es una medición de uso global o mínimo.
- Salida: `NanoOS 0.1 | AArch64 / Zig`, `CPU: EL1; BSS: OK`, `NANO_BOOT_OK` y `SMOKE OK`.
- La segunda ejecución resuelve la dependencia de ROM de red sin instalar dispositivos innecesarios.
- [Issue #1](https://github.com/Dekeitt/nano-os/issues/1): siguientes tareas de vectores de excepción, GICv2 y temporizador.

Hito 01 cerrado como verificado para QEMU. No hay prueba en hardware físico.

## 2026-12-27 — Hito 02: excepciones y reloj

- Implementados los 16 vectores AArch64 y contrato explícito de contexto de 816 bytes entre ensamblador y Zig.
- Prueba BRK controlada: verificar síndrome, ELR, retorno ERET y registros de prueba; diagnóstico fatal para vectores no soportados.
- GICv2: habilitar PPI 30 en QEMU virt-8.2; reloj físico CNTP a 10 Hz nominales, contador incrementado solo por IRQ reales y estado de espera WFI.
- Se amplía la CI a ReleaseSmall y Debug, y se añaden siete pruebas del validador del host. Las siete pruebas Python pasan localmente; no hay Zig/QEMU instalados localmente. La prueba real queda pendiente de CI de la rama del hito.
- Documentación [Hito 02](02-excepciones.md) y [ADR-002](adr/0002-excepciones-y-timer.md).
