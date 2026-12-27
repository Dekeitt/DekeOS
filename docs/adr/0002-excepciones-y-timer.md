# ADR-002: excepciones EL1h y temporizador físico

- Fecha: 2026-12-27
- Estado: aceptada para el hito 02.

## Decisión

Mantener ARM64, Zig y el perfil QEMU sin cambios. Instalar una tabla de 16 vectores AArch64 y un contexto común de 816 bytes, incluyendo registros SIMD/FP y estado de retorno. El despacho en Zig distingue BRK controlado e IRQ. Todo otro vector se detiene con diagnóstico.

Usar GICv2 en modo sin seguridad, habilitar únicamente el PPI 30 y programar el temporizador físico CNTP desde su frecuencia CNTFRQ. 10 Hz para empezar, rearme relativo, EOI tras desactivar la fuente de nivel. Un solo CPU y sin IRQ anidadas. El núcleo duerme mediante WFI.

## Alternativas

- Preservar solo los registros que la ABI exige en una subrutina: no es válido por sí solo para excepciones asíncronas.
- No guardar SIMD y deshabilitarlo: reduciría el contexto, pero requeriría controlar rigurosamente las instrucciones emitidas por todos los módulos y revisar el contrato de compilador. Zig ya puede emitir SIMD.
- Temporizador virtual o GICv3: útiles en otras plataformas, no necesarios para el perfil actual.
- Acumulación de plazos absolutos: más precisión que el rearme relativo, pero se deja para la planificación avanzada.

## Consecuencias

La prueba síncrona comprueba retorno y registros conocidos; la prueba del temporizador confirma IRQ e ERET. Todavía no hay contexto de usuario ni scheduler. El temporizador no da tiempo de pared exacto. Los valores MMIO, ID y configuración están ligados a la placa emulada.
