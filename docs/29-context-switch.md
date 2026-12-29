# Hito 29 — Cambio de contexto, IPC directo y perfil en ARM64 físico

Continúa el [hito 28](28-kernel-optimization.md) sobre lo que quedaba entre dos
procesos: TLB, registros SIMD, copias de mensajes y viajes al coordinador. Las
decisiones están en el [ADR 0030](adr/0030-context-switch.md).

## Resultado

Instrucciones de invitado con `-icount` (deterministas), ReleaseSmall, 32 MiB:

| Medida | main | H28 | H29 |
|---|---:|---:|---:|
| IPC de 8 B, ida y vuelta entre dos procesos | 10.376 | 4.780 | 2.608 |
| IPC de 64 B, ida y vuelta | 11.044 | 5.504 | 3.280 |
| Syscall trivial (SVC 0) | 428 | 240 | 207 |
| Arranque del escritorio persistente | 1.199.519 | 568.879 | 531.799 |
| Sesión del escritorio persistente | 2.078.024 | 1.001.913 | 929.955 |

| Por excepción o cambio | main | H28 | H29 |
|---|---:|---:|---:|
| Frame de excepción | 816 B | 816 B | 352 B |
| Registros q guardados y restaurados por syscall o IRQ | 32 | 32 | 4 |
| Invalidaciones de TLB por cambio de proceso | 2 completas | 1 (`ASIDE1IS`) | 0 |

Una ida y vuelta incluye unas 670 instrucciones de los propios programas. Las
imágenes ocupan lo mismo que en H28; la gráfica baja una página y la de pruebas
IPC sube una, por las comprobaciones nuevas de su programa.

## Qué cambia

**ASID.** La VA pasa de 39 a 32 bits, suficiente para todo lo que se mapea. Así la
raíz L1 tiene cuatro entradas y cada proceso tiene la suya: tres del kernel y su
ventana EL0. Cambiar de proceso es una escritura de `TTBR0_EL1` con raíz y ASID a
la vez. Solo se invalida al retirar un proceso o su página compartida, siempre
antes de devolver los marcos o reutilizar el ASID.

**SIMD selectivo.** El kernel se compila sin NEON; su ensamblador usa solo q0–q3,
que siguen en el frame. q4–q31, FPCR y FPSR se quedan en los registros y se
cambian únicamente al entrar *otro* proceso. Uno nuevo carga ceros: nunca ve
restos del anterior.

**Entrega directa.** Si el receptor ya espera, el mensaje va de la página del
emisor a la suya con una copia en lugar de dos. Su destino se validó y auditó al
bloquearse; se exige que siga siendo suyo, escribible y sin cambios de mapeo. Si
algo falta (otro mensaje en cola, buffer pequeño, rango que cruza página) decide
el buzón, sin cambios de ABI ni de orden.

**Relevo.** Cuando un proceso se bloquea, la misma excepción continúa con el
receptor que acaba de despertar o, si no lo hay, con el siguiente listo. No se
pasa por el coordinador. El turno circular no avanza con los relevos, así que dos
procesos que se hablan sin parar no dejan fuera a los demás: cada tick vuelve al
coordinador y este al siguiente de la rueda.

**De paso.** El plan de acceso a memoria de usuario se construye en su destino:
devolverlo por valor costaba un `memcpy` por syscall. Las rutinas de ensamblador
ocupan el hueco de 1,9 KiB que dejaba la alineación de la tabla de vectores.

## Perfil en ARM64 físico

`benchmarks/kvm_profile.py` ejecuta la sesión validada del escritorio en KVM bajo
`perf` y da ciclos de invitado por función, además de fallos de TLB, recorridos de
tablas, fallos de caché y saltos mal predichos. El workflow manual
`nanobench-arm64-hardware.yml` lo incluye. Requiere ARM64 con `/dev/kvm`, QEMU,
Zig 0.15.2, binutils AArch64, y `perf` con permiso para contar el invitado:

```sh
zig build persistent-image -Dsymbols=true --prefix /tmp/sym
NANOBENCH_HARDWARE_ID=mi-placa python3 benchmarks/kvm_profile.py \
    /tmp/sym/bin/nano-persistent.elf --output perfil.json
```

**No se ha ejecutado todavía**: los ejecutores ARM64 de GitHub no tienen `/dev/kvm`
([hito 34](36-bigger-editor.md)) y no hay otro hardware disponible. Están probados
el análisis de resultados y la negativa a recurrir a TCG, no la captura real.

## Comprobaciones

- La prueba IPC de EL0 llena q4–q31, FPCR y FPSR con un patrón propio en cada
  proceso y los verifica tras cada bloqueo, relevo y tick; al nacer exige ceros.
- El humo IPC exige al menos un mensaje directo por sesión y, en Release, al
  menos un relevo. Debug no releva: audita cada conmutación en el coordinador.
- Mutaciones: quitar el cambio de SIMD, dejar pasar los registros del proceso
  anterior, no restaurar `SP_EL0` o no cambiar de espacio hacen fallar la prueba.
- `tests/test_kernel_simd.py` impide que otro ensamblador use q4–q31, y
  `mem-test` cubre también el relleno de rectángulos (864 combinaciones).

## Límites

- TCG cuenta instrucciones, no ciclos. QEMU además vacía su TLB al cambiar de
  ASID: **el beneficio del ASID no se ve aquí y una invalidación olvidada tampoco**.
  Lo sostienen el diseño (se invalida siempre antes de reutilizar) y la revisión;
  confirmarlo es lo primero que debe hacerse en una placa.
- Hay cuatro espacios como máximo, tantos como procesos. Más exigirían repartir
  ASID por generaciones.
- El experimento NanoBench `send-direct` compara dos variantes del buzón; ahora la
  ruta medida apenas lo usa y su resultado esperable es un empate.
