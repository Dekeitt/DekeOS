# Hito 01 — El primer arranque

## Objetivo

Arrancar un programa Zig freestanding AArch64 y obtener por UART, desde el kernel real dentro de QEMU, un marcador verificable. No se implementa todavía un cargador ni se arranca Linux.

## Plataforma

QEMU `virt-8.2`, Cortex-A53, un CPU, 32 MiB RAM, GICv2, sin virtualización ni Secure World; sin dispositivos de red predeterminados (`-nic none`). El perfil se fija porque no todos los dispositivos MMIO de `virt` tienen direcciones garantizadas entre versiones. La UART PL011 usa 0x09000000 en este perfil y un reloj de 24 MHz. Un futuro lector DTB sustituirá las constantes específicas de plataforma.

En el arranque bare-metal de un ELF con `-kernel`, QEMU coloca el DTB al comienzo de RAM; en el arranque Linux mediante imagen no ELF el contrato es diferente (x0 contiene la dirección). No asumimos el segundo protocolo.

## Mapa de memoria inicial

| Región | Dirección |
|---|---|
| MMIO UART PL011 | 0x09000000 |
| Inicio de RAM y DTB | 0x40000000 |
| Entrada del ELF | 0x40080000 |
| .text, .rodata, .data, .bss | desde 0x40080000 |
| Pila del kernel | 16 KiB, tras .bss, crece hacia abajo |
| Límite exclusivo RAM | 0x42000000 |

**Nota histórica:** el hito 03 amplía el hueco DTB a 1 MiB y mueve la entrada a 0x40100000. Los valores siguientes describen el hito 01 original. Es un mapa físico inicial; aún no configuramos traducción virtual. El espacio de 512 KiB entre base de RAM y kernel queda reservado en este diseño para el DTB y el hueco de arranque, no para el asignador. El linker limita el kernel al final de RAM.

```mermaid
flowchart TD
    Q["QEMU carga ELF64"] --> E["_start en 0x40080000"]
    E --> A["Enmascarar excepciones asíncronas / elegir SP"]
    A --> B["Pila alineada a 16 bytes"]
    B --> C["Poner BSS a cero"]
    C --> L["Leer CurrentEL y habilitar SIMD en EL1"]
    L --> K["kernel_main en Zig"]
    K --> U["Inicializar PL011 y comprobar EL1 y BSS"]
    U --> O["Emitir NANO_BOOT_OK"]
    O --> W["WFE: espera indefinida"]
```

## El ensamblador de entrada

`src/arch/aarch64/boot.S` es un puente: no podemos usar una función Zig/C convencional antes de que exista una pila válida. Preparamos SP y BSS, leemos el nivel de excepción real y lo pasamos como argumento x0 (AAPCS64). Configuramos CPACR_EL1 para permitir las instrucciones FP/Advanced SIMD que el compilador podría generar. No deshabilitamos la protección para aplicaciones porque todavía no existe EL0.

En EL1 las excepciones asíncronas están enmascaradas; una excepción síncrona no tiene todavía un manejador instalable. La próxima fase creará la tabla de vectores VBAR_EL1 y los diagnósticos de ESR_EL1, ELR_EL1 y FAR_EL1.

## El enlace

`linker.ld` decide dónde se cargará cada sección. `NOLOAD` reserva espacio de memoria sin meter 16 KiB de ceros para la pila dentro del archivo. Los segmentos distinguen R-X, R-- y RW-; aún no son protecciones aplicadas por MMU, que vendrá más adelante.

## La UART

Una UART envía bytes a través de un puerto serie. QEMU transforma estos en caracteres de la terminal. PL011 tiene registros MMIO: leer FR y esperar mientras TXFF sea 1 evita escribir con la FIFO llena. Escribir DR transmite un byte. Zig usa un puntero `*volatile u32` para que las operaciones MMIO no se eliminen ni conviertan en simples accesos a memoria normal. No hay todavía interrupciones ni cola de transmisión. En hardware real hará falta verificar reloj, pinmux, mapa, permisos y atributos de memoria.

## Cómo verificar

```sh
zig build
zig build check
zig build test
```

La primera prueba analiza el ELF sin ejecutar código y comprueba arquitectura, punto de entrada, límites de segmentos y ausencia de enlazado dinámico y W+X. La segunda arranca QEMU cinco segundos y exige tres marcadores emitidos desde el kernel. No toma el mero inicio de QEMU como prueba de éxito.

La espera al final es deliberada: no hay apagado PSCI implementado, ni procesos, ni terminal interactiva. El test detiene el emulador en el host.

## Referencias

- [QEMU: plataforma virt](https://www.qemu.org/docs/master/system/arm/virt.html).
- [Zig 0.15.2: lenguaje](https://ziglang.org/documentation/0.15.2/).
- [Arm: excepciones y privilegio AArch64](https://developer.arm.com/documentation/102412/latest/).
- [Arm: PL011 UART TRM](https://developer.arm.com/documentation/ddi0183/latest/).
- [AAPCS64](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst).

## Resultado verificado

[GitHub Actions #2](https://github.com/Dekeitt/nano-os/actions/runs/52020694456) (commit `2dd55465c0bfe9b4c5665404cc9e98e483aee7d1`), 2026-12-26:

```text
ELF OK: AArch64, entry=0x40080000, archivo=8744 bytes, memoria PT_LOAD=16897 bytes
NanoOS 0.1 | AArch64 / Zig
CPU: EL1; BSS: OK
NANO_BOOT_OK
SMOKE OK: kernel AArch64 alcanzó la espera en EL1.
```

Todos los pasos del job concluyeron con éxito. Son 8.54 KiB de archivo ELF y 16.50 KiB de memoria PT_LOAD, incluida la pila de 16 KiB. No se ha medido todavía el uso global de RAM ni la latencia de arranque. Los marcadores comprueban este camino de arranque en el emulador, no la compatibilidad con placas físicas ni todas las propiedades del estado de la CPU.
