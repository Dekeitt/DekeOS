# ADR 0025 — Saneado explícito u64 y comprobación de bloques por bitmap

Estado: aceptado, [CI #147](https://github.com/Dekeitt/nano-os/actions/runs/52353379564).
El defecto u64 en Small lo revisa el [ADR 0026](0026-hot-paths.md).

Contexto: H23 recupera 1020 KiB netos sin nuevas tablas ni estado.
Small tarda ~7,4 ms en limpiar el hueco; comprobar contigüidad de cada
bloque de 2 MiB recorre 512 marcos y realiza búsquedas redundantes.

Decisión candidata: para Small, limpiar la misma página validada con
stores u64 desde Zig para evitar un posible memset byte a byte; conservar
memset en otros modos hasta medir. Para la MMU, aprovechar monotonía
estricta de las direcciones físicas ordenadas: verificar extremos y
consultar máscaras de las palabras del bitmap reservado. Sin estado
nuevo, sin depender de un descriptor único (regiones adyacentes válidas).
Solo contar consultas en benchmark. No alterar PMM de ejecución,
permisos, granularidad, reservas, ABI ni vida de DTB. Mantener opciones
de referencia por separado para factorial 2x2 de regresión.

Alternativas: omitir limpieza (riesgo de datos residuales), DC ZVA
(consultar capacidad y restricciones de caché/MMU), mezclar optimizaciones
sin aislarlas (mala medición), bitmap duplicado (RAM innecesaria).
El resultado real decide qué valores quedarán por defecto.


Decisión final: C (u64/bitmap) para ReleaseSmall, D (memset/bitmap)
para Debug. ReleaseFast conserva memset, sin factorial específico.
La mediana conjunta Small 6,620→1,631 ms (-75,4 %) y Debug
6,853→3,369 ms (-50,8 %) justifica el bitmap; u64 en Debug resulta
~3x más lento en saneado. El ELF Small no crece; PT_LOAD normal
mínimo/persistente +120/+100 B, sin aumentar páginas estáticas.
Debug normal tampoco aumenta páginas; Debug instrumentado bitmap añade
una página estática y deja 254 páginas netas recuperadas en H23 A/B.
40 sesiones exactas y todas las regresiones verdes. Sin nuevo estado,
dependencias en invitado ni cambio de ABI. El examen por símbolos de
ReleaseSmall salió vacío debido al strip; en Debug se observó memset
vectorizado. No se afirma auditoría máquina Small completa ni rendimiento
de hardware real. [Datos y análisis](../24-boot-speed.md).
