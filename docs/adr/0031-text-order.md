# ADR 0031 — Texto como orden de dibujo y registro bajo demanda

Estado: aceptado, H30.

## Contexto

La primera pantalla necesitaba 936 rectángulos, casi todos trozos de letras. Cada
uno se generaba en EL0, se copiaba y se validaba. Además, cada repintado escribía
una línea por el puerto serie, útil solo para las pruebas.

## Decisión

1. **Ampliar el lote, no añadir una syscall.** `reserved` debía ser cero, así que
   usarlo no cambia ningún lote válido. Texto y rectángulos conservan su orden y se
   aceptan o rechazan juntos.
2. **La orden lleva la parte visible.** El kernel no recorta: valida que cabe. El
   trabajo por lote sigue acotado por el mismo límite de área.
3. **Fuente fija en el kernel.** 413 bytes que antes estaban en el compositor.
4. **Registro por `bootargs`, valor exacto `frame-log`.** Se copia al leer el DTB,
   antes de recuperar su memoria. Cualquier otro valor se ignora.

## Alternativas descartadas

- **Enviar el mapa de bits de cada glifo**: deja la fuente en EL0, pero exige una
  orden por letra.
- **Fuente cargable o Unicode**: nada la necesita todavía y añade estado que validar.
- **Imagen de pruebas aparte con el registro compilado**: las pruebas dejarían de
  comprobar el binario que se entrega.

## Consecuencias

- El kernel conoce una fuente; cambiarla ya no depende solo del compositor.
- Quien lea `frame=` debe arrancar con `-append frame-log`.
