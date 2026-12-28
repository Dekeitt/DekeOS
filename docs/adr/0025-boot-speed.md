# ADR 0025 — Saneado explícito u64 y comprobación de bloques por bitmap

Estado: propuesto, pendiente de CI.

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
