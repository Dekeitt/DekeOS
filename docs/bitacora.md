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
