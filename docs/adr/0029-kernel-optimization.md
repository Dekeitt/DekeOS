# ADR 0029 — Auditar al cambiar, invalidar lo justo y alineación estricta

Estado: aceptado, H28.

## Contexto

Tras H26 quedaban tres costes repartidos por todo el kernel: comprobaciones
completas repetidas sin que nada hubiera cambiado, invalidaciones de TLB más
amplias de lo necesario y rutinas que trabajaban por elemento. Además, QEMU
ocultaba accesos desalineados previos a la MMU.

## Decisión

1. **Auditoría por generación.** `virtual.epoch` cambia con toda operación que
   altera una hoja, una rama o la propiedad de un marco. Una auditoría vale
   mientras no cambie. `audit.every_time` (Debug o autopruebas) la repite siempre.
   Son comprobaciones de coherencia del propio kernel: la protección frente a EL0
   la dan la MMU y la validación de punteros, que no se relajan.
2. **Mantenimiento de TLB.** La arquitectura no permite guardar en el TLB una
   entrada que da fallo de traducción, luego inválida→válida solo necesita
   `DSB ISHST; ISB`. Las hojas de identidad son globales: `TLBI VAAE1IS` de su VA.
   Las de EL0 son nG: `TLBI ASIDE1IS`. Se conserva break-before-make.
3. **`strict_align` en el kernel y `SCTLR_EL1.A` hasta la MMU.** El compilador no
   emite accesos desalineados y QEMU los detecta si alguien los introduce. EL0
   se compila sin la restricción porque siempre tiene la MMU activa.
4. **Un punto de fallo por arranque y por excepción.** `@errorName` incluye los
   nombres de todos los errores del programa; `error_name.of` solo los del conjunto.

## Alternativas descartadas

- `strict_align` sin más: +4 KiB y casi el doble de instrucciones de sesión.
- Corregir solo los accesos detectados: dependía de dónde cayera cada constante;
  tres de ocho imágenes seguían fallando tras el primer arreglo.
- `DC ZVA` para sanear: exige memoria Normal y tamaño leído de `DCZID_EL0`; el
  saneado principal ocurre sin MMU.

## Consecuencias

- Toda operación nueva que toque mapeos debe incrementar `virtual.epoch`.
- La base de un DTB o de un ELF debe estar alineada (4 y 8 bytes); si no, se
  rechaza con `error.Unaligned`.
- Release repite menos comprobaciones internas que Debug; CI ejecuta ambos.
