# ADR 0026 — Primitivas de memoria propias y consola por eventos

Estado: aceptado, [CI #152](https://github.com/Dekeitt/nano-os/actions/runs/52356916262).

Contexto: un perfil por instrucciones del sistema completo muestra que,
en ReleaseSmall, dominan una espera activa de autoprueba y el memset byte a
byte de compiler_rt, no los subsistemas ya optimizados. La shell ocupa la
CPU entera en el prompt.

Decisión:

- `mem.S` sustituye memset/memcpy/memmove en kernel y programas EL0, solo
  con accesos alineados y sin DC ZVA, para que valga antes de la MMU.
  `-Dmem-asm=false` conserva compiler_rt en el kernel como referencia.
- La IRQ RX de PL011 se usa solo para despertar WFI; no hay búfer en
  interrupción ni estado nuevo. La ABI de lectura no cambia.
- Las autopruebas que cuestan tiempo de arranque se compilan solo en los
  perfiles que las comprueban (`-Dpreempt-probe`).
- El cargador admite `p_align` 16..4096 en el archivo; la VA sigue alineada
  a página.
- Se revisa el ADR 0025: con `mem.S`, sanear con memset es el valor por
  defecto también en Small. El bitmap se mantiene.

Alternativas: compilar todo en ReleaseFast (imagen mayor, no evita la
espera activa ni el sondeo); DC ZVA (exige MMU y caché activas); búfer RX en
interrupción (más estado y reentrada sin beneficio a este ritmo); comprimir
los ELF embebidos (descompresor en el kernel).

Consecuencias: ~120 líneas de ensamblador que mantener, cubiertas por un
probe de 10.032 casos en el invitado. El arranque persistente normal ya no
fuerza una preempción; la siguen comprobando el perfil `apps` y el
benchmark de reposo. [Datos y límites](../26-hot-paths.md).
