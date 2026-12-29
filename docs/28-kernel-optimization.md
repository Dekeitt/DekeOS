# H28 — Optimización de todo el kernel

Revisión completa del kernel buscando instrucciones, páginas y trabajo repetido.
Sin cambios de ABI, de W^X ni de aislamiento. Decisiones en el
[ADR 0029](adr/0029-kernel-optimization.md).

## Resultado

QEMU 8.2.2 TCG, cortex-a53, 32 MiB, ReleaseSmall. Instrucciones de invitado,
no ciclos: TCG no modela caché, TLB ni segmentación.

| Imagen persistente | `main` (H26) | H28 | Cambio |
|---|---:|---:|---:|
| Arranque hasta el primer frame | 1.199.519 | 568.879 | −53 % |
| Sesión completa | 2.078.024 | 1.001.913 | −52 % |
| ELF | 86.640 B | 78.464 B | −9 % |
| Kernel cargado | 29 páginas | 26 páginas | −12 KiB |

| Imagen | Páginas del kernel | Páginas libres (32 MiB) |
|---|---:|---:|
| apps | 25 → 24 | 8.159 → 8.160 |
| desktop | 19 → 17 | 8.165 → 8.167 |
| gfx | 14 → 14 | 8.170 → 8.170 |
| ipc | 19 → 17 | 8.166 → 8.168 |
| persistent | 29 → 26 | 8.155 → 8.158 |
| shell | 17 → 16 | 8.168 → 8.169 |
| storage | 19 → 17 | 8.165 → 8.167 |
| mínima | 11 → 11 | 8.174 → 8.174 |

Una syscall trivial (reloj) baja de unas 400 a unas 220 instrucciones de kernel.

## Qué cambia

- **Auditorías por cambio.** Los recorridos de tablas y las sondas `AT` se
  repetían en cada syscall y en cada cambio de contexto. Ahora se hacen cuando
  cambia un mapeo (`virtual.epoch`). Debug y las imágenes con autopruebas siguen
  auditando siempre (`src/audit.zig`). Los permisos los aplica la MMU igual que
  antes y cada puntero de EL0 se valida en cada llamada.
- **TLB.** Pasar de entrada inválida a válida no invalida nada; cambiar una hoja
  global invalida solo su VA; retirar un proceso conserva las entradas del kernel.
- **Arranque.** Un único recorrido del DTB para memoria y rutas IRQ, hojas
  contiguas mapeadas por tramos y saneado por tramos.
- **Gráficos.** Relleno por bloques de 128 B, sin recortar dos veces, y daño ya
  cubierto descartado antes de fusionar.
- **Copias.** `memset` a 128 B por vuelta y `memcpy` a 64 B, con restos por
  8/4/2/1 en vez de byte a byte.
- **UART.** Una lectura de estado por cada 16 bytes si la FIFO está vacía.
- **Vectores.** El preámbulo cabe en la propia entrada: un salto y una tabla menos.
- **EL0.** La GUI recorre los tramos de cada glifo con `clz`: 192.575 → 99.325
  instrucciones en el arranque.
- **Tamaño.** Nombres de error solo de los conjuntos usados (`error_name.zig`),
  VFS de RAM fuera de las imágenes que no lo usan, funciones de `cpu.S`
  descartables por el enlazador, ELF embebidos sin tabla de secciones.

## Fallo encontrado: accesos desalineados antes de la MMU

Con la MMU apagada la RAM se comporta como Device y un acceso desalineado
aborta. QEMU 8.2 no lo emula, así que nunca se había visto: `main` emitía cargas
de 16 bytes a direcciones alineadas a 8 en los cinco perfiles comprobados. En una
placa, o en KVM, el kernel se habría detenido al imprimir `VBAR`.

- `boot.S` activa `SCTLR_EL1.A` hasta encender la MMU. QEMU sí emula ese bit,
  de modo que todas las pruebas de arranque comprueban ya la regla real.
- El kernel se compila con `strict_align`. Expresar la alineación conocida en el
  DTB, los ELF y las peticiones GPU evita su coste: sin eso eran +4 KiB y el
  relleno costaba cinco veces más.
- `zig build mem-test` contrasta `mem.S` con una referencia byte a byte:
  139.520 combinaciones de tamaño, alineación y solape, con vecinos vigilados. Al
  final fuerza un acceso desalineado para probar que la trampa está activa.

## Límites

- Nada de esto se ha medido en hardware físico. Reducir invalidaciones de TLB no
  se aprecia en TCG.
- El coste restante por syscall es sobre todo guardar y restaurar contexto.
- No se toca `allocateRun`/`freeRun`: corresponde a H25/H27.
