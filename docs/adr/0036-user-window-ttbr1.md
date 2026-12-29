# ADR 0036 — Aplicaciones en TTBR1 y datos junto a la pila

Estado: **aceptado**. Medidas en el [hito 35](../37-user-window.md). Sustituye la
ventana `L1[3]` del [ADR 0007](0007-ventana-el0.md) y la raíz por proceso del
[ADR 0030](0030-context-switch.md).

## Contexto

Cada aplicación gastaba dos páginas en tablas, una de ellas con una sola entrada útil, y
otra página entera para 8 bytes de datos.

## Decisión

1. **El kernel en `TTBR0`, las aplicaciones en `TTBR1`.** Con `T1SZ=39` la ventana mide
   32 MiB y el recorrido empieza en L2: la raíz son 16 entradas, 128 bytes, y basta una
   tabla de 4 KiB por proceso. 39 es el máximo que admite toda CPU ARMv8.
2. **El ASID sale de `TTBR1`** (`TCR_EL1.A1=1`). Raíz y ASID siguen cambiando en una
   sola escritura.
3. **Sin proceso, una raíz vacía.** No se usa `EPD1`: cambiar `TCR_EL1` en cada
   conmutación es más caro y sus bits pueden quedar en el TLB.
4. **Los datos pequeños van al final de la página de pila.** El cargador admite un
   único segmento RW ahí, exige que queden al menos 3 KiB de pila y arranca el programa
   con el SP justo debajo. Nunca código ni constantes.

## Consecuencias

- **La dirección base de los programas cambia** a `0xfffffffffe000000`. Es una ruptura
  de ABI: hay que volver a enlazar. No existe ningún programa fuera de este repositorio,
  y el cargador rechaza los antiguos.
- El kernel no se mueve: sigue en direcciones identidad.

## Alternativas descartadas

- **Kernel en `TTBR1` y aplicaciones en `TTBR0`**, lo habitual: conserva las direcciones
  bajas, pero obliga a reubicar el kernel sin ahorrar un byte más.
- **Usar una misma página como L2 y L3**: ahorra lo mismo, pero una página escribible
  por el programa podría leerse como tabla. Rompe el aislamiento.
- **Datos al principio de la página de pila**: un desbordamiento los pisaría en silencio
  antes de llegar a la guardia.
