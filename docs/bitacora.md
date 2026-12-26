# Bitácora de desarrollo

## 2026-12-26 — Inicio de NanoOS

- Se crea el repositorio y se fija AArch64 + Zig siguiendo la decisión del usuario.
- Se establece el perfil inicial QEMU virt-8.2 y el arranque directo de ELF.
- Se incorpora la primera versión del código: entrada en ensamblador, enlace físico, inicialización de UART y marcador de arranque.
- Se añaden validación estructural de ELF y prueba de arranque automatizada.
- Se documentan arquitectura, hoja de ruta, fuentes y decisiones.
- En el entorno de creación no están disponibles los binarios de Zig o QEMU; las pruebas nativas del kernel dependen de CI. No se comunica el arranque como comprobado hasta observar los resultados.

Próximo paso: verificar la CI y, una vez superado el primer hito, implementar vectores de excepción AArch64 y temporizador.
