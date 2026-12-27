# Hito 09 — ELF64 y ciclo de vida de un proceso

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

ELF header de 64 B y hasta ocho program headers de 56 B. Se verifican magic, clase/endianness/version, ET_EXEC, EM_AARCH64, límites de tabla y archivo, overflow, p_align=4 KiB, VA y offsets alineados, tamaños, permisos, no solapamiento de hojas, entrada alineada en bytes RX respaldados por archivo. PT_NULL se ignora; salvo PT_LOAD se rechaza todo lo demás. No se interpreta section header ni p_paddr. Ficheros de hasta 128 KiB, máximo 16 páginas imagen, pila adicional.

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

Estado ready → running → stopped. Solo un dueño activo uniprocesador. La excepción inferior recibe el frame desde el vector EL0; SVC modifica x0 o emite acción de salida, IRQ retorna al mismo frame; una excepción síncrona no SVC termina el contexto y vuelve a una continuación EL1 fija. El reaper se ejecuta en EL1 **fuera del manejador**, no reutiliza memoria antes de TLBI.

- Parser nativo: entrada válida/BSS, cabecera truncada, clase/máquina/tipo, overflow, W^X, PT_INTERP/PT_DYNAMIC, páginas solapadas, guardia y punto de entrada inválido.
- Constructor nativo: permisos RX/RO/RW, guardias, huecos y rollback por agotamiento/colisión.
- Invitado: ELF real, comprueba .data y 8192 B de BSS cero, escribe desde RO y desde un buffer que cruza dos páginas RW, rechaza cruce de pila→guardia; espera IRQ mediante info(ticks) y sale 23. Cuatro ejecuciones provocan abortos de guardia, escritura al código, ejecución NX y MMIO; el núcleo termina cada una, recupera páginas y inicia otra ejecución normal.
- Inyección de error de reserva para cada una de las páginas de tablas/imagen/pila, rechazo de cabecera y truncado. Al terminar cada programa: mapas retirados, contabilidad original, marcos limpios y alias RW/NX restaurados; el reloj se comprueba después. El ELF normal no incluye imagen/cargador de prueba.

## Límites
No hay múltiples procesos residentes, VFS, argv/envp, señales, preempción EL0, relocaciones, ni carga desde programas externos. No se mide aún latencia ni hardware físico. Resultados de Zig/QEMU pendientes; el validador Python pasa 30 pruebas locales.

[ADR-009](adr/0009-proceso-elf.md)
