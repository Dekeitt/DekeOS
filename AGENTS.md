# Guía de trabajo de NanoOS

- Documentar cada decisión arquitectónica significativa en `docs/adr/` y cada hito en `docs/`. Actualizar `docs/bitacora.md` con verificación real, fallos y limitaciones.
- Zig 0.15.2, AArch64 freestanding, sin libc, sin dependencia de Linux dentro de la VM.
- Mantener pequeños los módulos, el ensamblador y la API. Evitar dependencias nuevas salvo justificación.
- Ningún hito se considera verificado sin pasar sus pruebas. Ejecutar `zig build` y `zig build test`; si no se dispone de herramientas, indicar qué no se ha verificado.
- Mantener `zig build check` sin QEMU y las pruebas de arranque de CI.
- Usar hardware emulado hasta acordar la placa; no escribir discos físicos ni instalar firmware.
- No introducir cambios de licencia, visibilidad, hardware objetivo o ABI irreversible sin documentarlos y consultar cuando afecten al alcance acordado.
