# H26 — Auditoría de rutas calientes

Estado: verificado en [CI #152](https://github.com/Dekeitt/nano-os/actions/runs/52356916262).

H17–H24 optimizaron subsistemas concretos. H26 parte de la pregunta
inversa: ¿en qué se gastan realmente las instrucciones? Se perfila el
sistema completo con un plugin TCG que cuenta instrucciones de invitado
por símbolo y se corrige lo que domina, de mayor a menor.

## Qué se encontró

| Hallazgo | Coste observado | Cambio |
|---|---|---|
| La calculadora esperaba activamente un tick completo en cada arranque: autoprueba de preempción heredada de H15 | hasta 100 ms y ~52.000 SVC antes del primer frame | Solo con `-Dpreempt-probe`, activo en el perfil `apps` y en los benchmarks que la necesitan |
| `memset`/`memcpy` de compiler_rt en ReleaseSmall recorren byte a byte | ~3 instrucciones/byte; 65 % de una sesión sin este cambio | `src/arch/aarch64/mem.S`, bloques de 64 B |
| La shell sondeaba stdin sin dormir | 100 % de un núcleo del host en el prompt | WFI con IRQ de recepción PL011 |
| La shell de disco solo miraba la UART en cada tick | 50 ms de mediana por respuesta | El byte despierta el WFI |
| Cada ELF embebido se rellenaba a 4 KiB por segmento | ~41 KB de ceros en la imagen persistente | Offsets alineados a 16 B |
| Cada SVC recorría dos veces las tablas para validar el origen y recalculaba atributos | ~23 % de las instrucciones por SVC en IPC | Una sola validación; atributos calculados en compilación |
| `Surface.fill` escribía píxel a píxel; `cat` hacía una syscall por carácter | — | Bloques de 16 B; una escritura por tramo de línea |

## Resultados

Referencia: H24 (`a90af94`). ReleaseSmall, 32 MiB, QEMU 8.2.2 TCG.

| Medida | H24 | H26 | |
|---|---:|---:|---:|
| Instrucciones hasta el primer frame | 19.924.830 | 1.199.519 | −94,0 % |
| Instrucciones, sesión persistente completa | 24.438.044 | 2.078.028 | −91,5 % |
| Primer frame en host, mediana (n=16) | 158,9 ms | 77,8 ms | −51 % |
| CPU del host hasta el primer frame, mediana | 150 ms | 65 ms | −57 % |
| CPU del host, sesión completa, mediana | 230 ms | 140 ms | −39 % |
| CPU del host, shell en reposo | 100 % | 0,5 % | |
| Shell de disco, Intro → prompt, mediana (n=20) | 50,27 ms | 0,46 ms | |
| Instrucciones por SVC, perfil IPC | ~541 | ~417 | −23 % |
| Páginas libres al arrancar, persistente | 8145 | 8155 | +40 KiB |

Los tiempos de host incluyen arrancar el proceso QEMU, así que el
porcentaje infravalora la mejora del invitado. Las dos filas de consola
se compararon con H23 (`01249fc`); H24 no toca la ruta de consola.
Rangos del primer frame: 153,3–182,7 y 66,1–107,7 ms, sin solape.

| ELF / PT_LOAD (B) | H24 | H26 |
|---|---:|---:|
| persistente | 127.600 / 151.968 | 86.640 / 111.264 |
| shell | 66.120 / 84.280 | 45.640 / 62.568 |
| ipc | 57.912 / 80.872 | 49.720 / 70.132 |

El mínimo conserva 25.120 B de ELF y pasa a 41.092 B de PT_LOAD.

Aislando `mem.S` con `-Dmem-asm=false`: 5.323.717 → 1.199.519
instrucciones de arranque y 9.604.240 → 2.078.028 de sesión.

### Efecto sobre H24

H24 eligió stores u64 para sanear el DTB porque el memset de Small era
peor. Con `mem.S` ocurre lo contrario: los stores u64 pasan a ser el
primer coste del arranque (653.820 instrucciones, 37 %). El valor por
defecto de `-Dboot-scrub-words` es ahora `false` salvo en Small con
`-Dmem-asm=false`. El factorial H24 de CI usa esa misma opción para seguir
comparando lo que comparaba. La comprobación por bitmap no cambia.

## Diseño

**mem.S.** Todos los accesos están alineados a su tamaño, porque el kernel
usa estas rutinas antes de la MMU, donde la RAM se comporta como Device y
un acceso desalineado aborta. Por eso tampoco se usa DC ZVA. SIMD es seguro:
los vectores ya preservan q0–q31. Las copias con desalineación mutua
siguen siendo por bytes. Un probe en el invitado, antes de activar la MMU,
contrasta 10.032 combinaciones de alineación y longitud con un oráculo por
bytes y centinelas (`NANO_MEM_OK`).

**Consola.** `pl011.waitReadable()` desenmascara RX solo durante WFI, con
IRQ enmascaradas en la CPU: la línea despierta pero no se entrega. No se
pierden bytes entre comprobar y dormir porque la fuente es de nivel. Si un
GIC entregase una IRQ tardía, el vector la cierra. La ABI no cambia: la
lectura sin datos sigue devolviendo EAGAIN, ahora como máximo un tick
después.

**Cargador ELF.** Acepta `p_align` potencia de dos entre 16 y 4096 con
offset congruente. La VA de cada segmento sigue exigiendo página completa,
que es lo que sostiene W^X; los segmentos se copian, nunca se mapean desde
el archivo.

**SVC.** El único llamador que no validaba el origen antes de `handle()` lo
sigue validando dentro. Ninguna comprobación se elimina, solo su repetición.

## Reproducir

```sh
zig build persistent-image -Dsymbols=true --prefix /tmp/sym
python3 tests/tcg_profile.py /tmp/sym/bin/nano-persistent.elf
zig build shell-image storage-image
python3 tests/console_wait.py --shell zig-out/bin/nano-shell.elf --storage zig-out/bin/nano-storage.elf
```

`-Dsymbols=true` conserva los símbolos en Small, lo que también resuelve la
auditoría de desensamblado que quedó vacía en H24. `console_wait.py` falla
si una consola en reposo supera el 25 % de un núcleo.

## Verificación

[CI #152](https://github.com/Dekeitt/nano-os/actions/runs/52356916262) y local: `zig build test` en ReleaseSmall y Debug, 126/126 pasos y
88/88 pruebas Zig en cada modo (32/64 MiB); 52 pruebas Python; humo a
8 MiB de los perfiles mínimo, almacenamiento, aplicaciones y persistente;
y todos los pasos de benchmark H17–H24 de `ci.yml`, sin fallos. Las tablas de este
informe proceden de las medidas locales, no de CI.

## Límites

- Instrucciones TCG no son ciclos. No se afirma velocidad, latencia ni
  energía en hardware físico.
- Las instrucciones por SVC se midieron antes de los últimos retoques, que
  no tocan la ruta IPC.
- ReleaseFast no tiene comparación propia.

## Lo que queda, por orden de interés

> Los puntos 1 y 2 se implementan en el [hito 29](29-context-switch.md).

1. **ASID en el cambio de espacio.** Hoy se invalida toda la TLB
   (`vmalle1is`). Es probablemente el mayor coste en hardware real, pero
   QEMU no permite medirlo: conviene hacerlo con una placa delante.
2. **SIMD perezoso.** Cada excepción guarda y restaura 512 B de registros
   q aunque EL0 no los use.
3. **Una línea serie por frame.** Invisible en QEMU; a 115200 baudios son
   varios milisegundos por repintado. Debería ser opcional.
4. **`makeKernel` recibe ~28 booleanos posicionales.** Es un riesgo de
   mantenimiento más que de rendimiento; un struct lo resuelve.
5. **H25 (PMM contiguo) tiene poco retorno.** `allocateRun`/`freeRun` no
   aparecen entre los símbolos principales de ningún perfil medido.
   Se recomienda reconsiderar su prioridad.
