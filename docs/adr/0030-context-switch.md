# ADR 0030 — ASID con raíz propia, SIMD fuera del frame e IPC directo

Estado: aceptado, H29.

## Contexto

Cambiar de proceso editaba la raíz común e invalidaba en el TLB todo lo de EL0. Cada
excepción movía 1 KiB de registros q que el kernel casi no usaba. Cada mensaje se
copiaba dos veces y cada bloqueo volvía al coordinador.

## Decisión

1. **`T0SZ=32` y una raíz L1 por proceso.** Con 39 bits cada raíz habría costado
   una página; con 32 son 32 bytes. `TTBR0_EL1` lleva raíz y ASID en una sola
   escritura, sin estado intermedio. Las entradas L1 del kernel no cambian tras
   activar la MMU, así que copiarlas es seguro.
2. **El ASID es la posición en una tabla de cuatro.** Se libera ya invalidado
   (`TLBI ASIDE1IS`) y antes de limpiar los marcos. No hace falta reciclar.
3. **El kernel se compila sin FP/NEON.** Es lo que hace correcto guardar solo
   q0–q3: el compilador no puede emitir otros y una prueba vigila el ensamblador.
4. **q4–q31 se cambian al entrar otro proceso, sin trampas.** Un único dueño
   anotado en `fp.zig`; retirar un proceso lo anula.
5. **Caminos directos que solo pueden decir que no.** Entrega y relevo exigen
   todas sus condiciones y, si falta una, sigue el camino general ya probado. No
   sustituyen ninguna validación de rango, propiedad o permiso.

## Alternativas descartadas

- **Trampa por FP (`CPACR_EL1.FPEN`)**: el código EL0 usa NEON para copias y
  pagaría una excepción más por cambio; guardar 28 registros son 18 instrucciones.
- **Cambiar al receptor en el propio `send`**: añade un cambio de contexto por
  mensaje cuando el emisor va a bloquearse enseguida.
- **Relevar también en el tick**: ocurre 10 veces por segundo y el paso por el
  coordinador es lo que acota la espera de los demás.
- **Bitmap de procesos listos**: con cuatro ranuras no reduce trabajo medible.

## Consecuencias

- Ninguna VA puede superar 4 GiB sin revisar `T0SZ` y el tamaño de las raíces.
- Un ensamblador del kernel que necesite más de q0–q3 debe ampliar el frame.
- Los hilos EL1 cambian q4–q31 en el scheduler; solo existen en la imagen de
  autopruebas, y crear uno en otra es un error de compilación.
- El ASID debe validarse en hardware: QEMU no puede detectar un TLBI ausente.
