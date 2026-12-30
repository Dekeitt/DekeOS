# Guía de trabajo de dekeOS

- El objetivo es ser pequeño y rápido. Todo cambio dice cuánto mide antes y después: `stat zig-out/bin/dekeos.rom`, `zig build count` y, si puede afectar a la velocidad, `tools/bench.py`.
- Límites que no se pasan sin decidirlo en un ADR: 16 KiB de imagen (ADR 0003) y 24 KiB de RAM. Sin datos inicializados (lo impide el enlazador).
- Zig 0.15.2, AArch64 freestanding, sin libc ni dependencias.
- Decisiones de arquitectura en `docs/adr/`; verificación real, fallos y límites en `docs/bitacora.md`.
- Nada se da por verificado sin pasar `zig build test`. No se desactivan pruebas.
- Un arreglo de repintado se prueba con `same_after_reset`; uno de disco, leyendo la imagen desde fuera.
- Solo hardware emulado hasta acordar una placa. No escribir discos físicos.
- No cambiar licencia, visibilidad ni hardware objetivo sin documentarlo y consultarlo.
