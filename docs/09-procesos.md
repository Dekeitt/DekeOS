# Hito 09 — ELF64 y ciclo de vida de un proceso

> Desde el [hito 35](37-user-window.md), las aplicaciones viven en `TTBR1`, a partir de
> `0xfffffffffe000000`, con una tabla por proceso. Lo que sigue describe el diseño original.

## De una imagen a instrucciones

```mermaid
flowchart TD
    A["hello.elf / bytes en memoria"] --> B["Validar ELF64 + plan acotado"]
    B --> C["Reservar L2/L3, hojas imagen y pila"]
    C --> D["Copiar p_filesz; resto cero"]
    D --> E["Limpiar caché, sellar alias RO/NX, publicar slot"]
    E --> F["ERET a EL0t"]
    F --> G["SVC/IRQ: regresar al mismo contexto"]
    G --> F
    F --> H["exit o aborto síncrono: continuación EL1"]
    H --> I["Retirar raíz, TLBI, restaurar alias"]
    I --> J["Limpiar y devolver páginas al PMM"]
    B --> K["Error: sin reservas"]
    C --> L["Error: rollback de todas las reservas"]
    E --> L
```

El cargador no depende del sistema de archivos. Zig compila `apps/hello/main.zig` y un puente SVC mínimo a un ELF64 estático independiente (`zig-out/bin/hello.elf`). El script `tests/embed_elf.py` convierte sus bytes en una sección de solo lectura del ELF **probe**, sin resolver símbolos del programa en el núcleo.

## Subconjunto ELF

ELF header de 64 B y hasta ocho program headers de 56 B. Se verifican magic, clase/endianness/version, ET_EXEC, EM_AARCH64, límites de tabla y archivo, overflow, p_align=4 KiB (desde H26, 16 B..4 KiB en el archivo; la VA sigue alineada a página), VA y offsets alineados, tamaños, permisos, no solapamiento de hojas, entrada alineada en bytes RX respaldados por archivo. PT_NULL se ignora; salvo PT_LOAD se rechaza todo lo demás. No se interpreta section header ni p_paddr. Ficheros de hasta 128 KiB, máximo 16 páginas imagen, pila adicional.

| Rango/naturaleza | Permisos EL0 | Alias EL1 |
|---|---|---|
| Código PT_LOAD | R-X | RO/NX sellado |
| Constantes PT_LOAD | R-- | RO/NX sellado |
| Datos/BSS PT_LOAD | RW/NX | RW/NX |
| Pila (0xc01fe000 — 0xc01ff000) | RW/NX | RW/NX |
| Huecos y guardias | Sin mapeo | Sin mapeo |
| Kernel, MMIO, identidad física | Sin acceso | Permisos previos |

Las tablas se crean fuera de la raíz activa. Para cerrar alias de código, el loader requiere marcos con hoja identidad L3 existente; no divide bloques activos. En caso de hojas no disponibles, falla sin publicar nada. Primero DC CVAU por línea de I/D coherencia (CTR_EL0 DminLine), DSB, IC IALLU, DSB/ISB. Cada alias se cambia con break-before-make y TLBI. Al salir se retira la rama y se invalida TLB antes de restaurar los alias, limpiar y devolver marcos.

## Ciclo de vida y pruebas

Estado ready → running → stopped. Solo un dueño activo uniprocesador. Metadatos de proceso en un slot estático del probe, construcción in situ para limitar la presión de pila; el canario y margen inferior se comprueban en el ciclo de carga y retirada. La excepción inferior recibe el frame desde el vector EL0; SVC modifica x0 o emite acción de salida, IRQ retorna al mismo frame; una excepción síncrona no SVC termina el contexto y vuelve a una continuación EL1 fija. El reaper se ejecuta en EL1 **fuera del manejador**, no reutiliza memoria antes de TLBI.

- Parser nativo: entrada válida/BSS, cabecera truncada, clase/máquina/tipo, overflow, W^X, PT_INTERP/PT_DYNAMIC, páginas solapadas, guardia y punto de entrada inválido.
- Constructor nativo: permisos RX/RO/RW, guardias, huecos y rollback por agotamiento/colisión.
- Invitado: ELF real, comprueba .data y 8192 B de BSS cero, escribe desde RO y desde un buffer que cruza dos páginas RW, rechaza cruce de pila→guardia; espera IRQ mediante info(ticks) y sale 23. Cuatro ejecuciones provocan abortos de guardia, escritura al código, ejecución NX y MMIO; el núcleo termina cada una, recupera páginas y inicia otra ejecución normal.
- Inyección de error de reserva para cada una de las páginas de tablas/imagen/pila, rechazo de cabecera y truncado. Al terminar cada programa: mapas retirados, contabilidad original, marcos limpios y alias RW/NX restaurados; el reloj se comprueba después. El ELF normal no incluye imagen/cargador de prueba.

## Límites
No hay múltiples procesos residentes, VFS, argv/envp, señales, preempción EL0, relocaciones, ni carga desde programas externos. No se mide aún latencia ni hardware físico. Verificado en [CI #41](https://github.com/Dekeitt/nano-os/actions/runs/52121878431): 30 Python, 34 Zig, 29/29 pasos en ambos modos y seis arranques QEMU.

[ADR-009](adr/0009-proceso-elf.md)

## Resultados reproducibles

[CI #41](https://github.com/Dekeitt/nano-os/actions/runs/52121878431), commit `b4a041a`, 27 de diciembre de 2026.

| Compilación | ELF (B) | PT_LOAD (B) | Libres 32 MiB | Libres 64 MiB |
|---|---:|---:|---:|---:|
| ReleaseSmall normal | 25.120 | 40.860 | 7919 | No medido |
| ReleaseSmall probe | 78.616 | 95.168 | 7903 | 16095 |
| Debug normal | 1.242.632 | 193.868 | 7881 | No medido |
| Debug probe | 1.451.624 | 314.572 | 7849 | 16041 |

Cada instancia ocupa exactamente seis hojas de imagen/pila y dos tablas: 8 marcos (32 KiB). En ejecución, quedan 7895/16087 en ReleaseSmall y 7841/16033 en Debug. Todos vuelven al estado libre, limpios y sin traducciones de usuario; se verifican dos exit(23), cuatro abortos de proceso, ocho fallos inyectados de reserva y dos rechazos de encabezado por probe. 11 IRQ totales (6 scheduler, 2 probes EL0 anteriores, 2 ELF, 1 posterior). La aplicación está compilada ReleaseSmall en ambos modos del kernel.

Salida real ReleaseSmall 32 MiB (extracto):
~~~text
PROC: rollback attempts=8 invalid=2 restored=7903
PROC: run mode=0 entry=0x00000000c000001c pages=6 frames=8 free=7895
ELF stdout: hello
ELF cross: OK
PROC: exit mode=0 status=23 irq=1 restored=7903 unmapped=6
PROC: run mode=1 entry=0x00000000c000001c pages=6 frames=8 free=7895
PROC: fault mode=1 esr=0x0000000092000007 pc=0x00000000c0000120 far=0x00000000c01fd000 irq=0 restored=7903 unmapped=6
...
NANO_PROCESS_OK
TIMER: IRQ count=11
~~~

El ELF normal conserva 25.120 B de archivo (+168 B de PT_LOAD) y no contiene la aplicación ni el cargador sin referencias. El probe crece 24.592 B de archivo y 28.140 B de PT_LOAD frente al hito 08; incluye el archivo ELF independiente. No extrapolar al futuro kernel normal con ejecutables activos.

La [CI #40](https://github.com/Dekeitt/nano-os/actions/runs/52121520788) pasó ReleaseSmall pero falló en Debug con ProcessBusy después de las syscalls. Se eliminan copias de estructuras grandes en pila mediante un slot estático y construcción in situ; se añaden comprobaciones de canario y margen inferior de pila. CI #41 pasa ambos modos con la pila de boot original de 16 KiB, sin ampliar su reserva. No es una medición exhaustiva del máximo de pila.


**Continuación:** [Hito 10 — VFS](10-vfs.md) incorpora la tabla de FD propia del contexto y el cierre en el reaper.
