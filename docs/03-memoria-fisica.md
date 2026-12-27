# Hito 03 — Memoria física: del DTB al asignador

> Documento del estado anterior a activar la MMU. Véase [Hito 04](04-memoria-virtual.md) para el estado actual y el nuevo ELF de pruebas.

## Qué problema resuelve

Una dirección física identifica un byte de RAM o un registro de periférico. El kernel necesita saber qué RAM existe, qué parte ocupa él mismo y qué páginas puede entregar a otros subsistemas sin corromper datos.

Una página contiene 4096 bytes. No hay traducción de direcciones todavía: estamos en EL1 con MMU desactivada. Un marco físico libre no implica memoria virtual asignada ni acceso permitido a EL0.

## Flujo de arranque

~~~mermaid
flowchart TD
    A["QEMU virt: DTB al inicio de RAM"] --> B["Lector FDT v17"]
    B --> C["Intervalos RAM y reservas"]
    D["Símbolos linker: kernel / BSS / pila"] --> C
    C --> E["PMM: regiones ordenadas + dos bitmaps"]
    E --> F["allocate(): marco físico de 4 KiB"]
    F --> G["free(): devolver el marco"]
    G --> E
    E --> H["Hito 04: tablas de traducción"]
~~~

El arranque directo de ELF de QEMU virt deposita el DTB en 0x40000000; el script de enlace sitúa el kernel en 0x40100000. El hueco de arranque pasa de 512 KiB a 1 MiB porque QEMU genera un blob con esa capacidad y, si no cabe antes del ELF, no lo instala. El parser recibe un slice acotado: examina cabecera, tabla de reservas, tokens y propiedades big-endian. No copia el árbol ni almacena nombres dinámicamente. Lee nodos RAM de la raíz, las reservas del bloque memreserve y las regiones estáticas de /reserved-memory. Una reserva dinámica no interpretada provoca un error, no una omisión silenciosa. Se verifican tamaños, límites, alineaciones, aritmética y capacidad. No es un parser Device Tree general: no interpreta initrd en /chosen ni conserva atributos no-map para la MMU; este perfil no usa initrd. El hito 04 deberá distinguir reservas físicas de permisos de mapeo.

## Mapa de RAM en QEMU

~~~text
0x40000000  +-----------------------------+
            | DTB y hueco hasta kernel    | reservado
0x40100000  +-----------------------------+
            | código, rodata, data        | reservado
            | BSS: PMM, datos del kernel  | reservado
            | pila de 16 KiB              | reservado
__kernel_end+-----------------------------+
            | resto de la última página  | reservado
            +-----------------------------+
            | páginas físicas libres      |
            | (menos otras reservas DTB)  |
0x42000000  +-----------------------------+  RAM de 32 MiB
~~~

Con 64 MiB, el extremo superior es 0x44000000. Los periféricos MMIO no pertenecen a los intervalos RAM que gestiona el PMM. El mapa de reserva protege físicamente DTB, código, BSS y pila como un intervalo conservador; una MMU posterior deberá aplicar permisos adicionales.

## Dos bits por página

| used | reserved | Estado |
|---:|---:|---|
| 0 | 0 | Libre |
| 1 | 0 | Asignada |
| 1 | 1 | Reservada permanentemente |

No almacenamos una estructura por marco ni incluimos huecos de direcciones en el bitmap. Los intervalos de RAM alineados se ordenan y reciben índices contiguos. Las reservas se redondean hacia fuera; los intervalos RAM hacia dentro.

| RAM gestionada | Marcos | Bytes activos en los dos mapas |
|---:|---:|---:|
| 32 MiB | 8192 | 2048 |
| 64 MiB | 16384 | 4096 |

Es memoria activa lógica; la capacidad física de los dos arrays es siempre 4096 bytes en BSS, además de los descriptores y contadores. El límite de 64 MiB es deliberado para este perfil pequeño, no una limitación de ARM. Si cambia el perfil, revisar capacidad y después situar mapas dimensionados según RAM detectada.

## API y algoritmo

- allocate() devuelve una dirección física opcional. Escanea palabras de 64 bits a partir de una pista y usa @ctz para hallar el primer cero. Omite palabras llenas. Al agotarse devuelve null.
- free(addr) valida alineación, pertenencia a RAM, estado reservado y doble liberación. Actualiza el contador y retrocede la pista si procede.
- state(addr) distingue fuera de RAM, reservada, libre y asignada.
- La inicialización no usa heap; se realiza con IRQ enmascaradas. El PMM es de un único núcleo, no reentrante, sin política de puesta a cero.

La asignación no tiene garantía de tiempo constante: puede recorrer varias palabras y regiones. En el caso habitual evita reiniciar la búsqueda desde el principio. Dos mapas cuestan algo más que uno pero permiten impedir liberar reservas. No se precisa un buddy allocator mientras no haya demanda de bloques contiguos de múltiples páginas.

## Pruebas y optimización

Los tests nativos verifican entradas DTB sintéticas, reservas, regiones disjuntas, límites, agotamiento, reutilización y errores. La prueba QEMU escribe patrones en dos marcos físicos, verifica que no se solapan, rechaza liberaciones inválidas, agota el PMM y recupera todas las páginas; conserva las pruebas de excepción y reloj. El validador de host contrasta los contadores con la RAM configurada. ReleaseSmall y Debug se prueban con 32 y 64 MiB.

Dos optimizaciones de arranque a evaluar: recuperar el DTB/hueco de 1 MiB cuando ya no se necesite el árbol original (o compactarlo conservando toda información necesaria) y excluir la prueba exhaustiva y el BRK deliberado de una compilación de producción. La prueba exhaustiva es instrumentación temporal de desarrollo: más adelante separar los diagnósticos del arranque normal y medir ciclos de asignación, tiempos de arranque y bytes cargados. No eliminar validaciones ni contexto de excepciones solo para ahorrar bytes. No hay pruebas de hardware real, SMP, memoria virtual, ni tiempo de latencia.

## Resultados verificados

[CI #11](https://github.com/Dekeitt/nano-os/actions/runs/52078807550), commit 39d44b8, Zig 0.15.2 y QEMU 8.2.2: 9 pruebas Python, 4 pruebas nativas Zig y las cuatro ejecuciones QEMU completadas correctamente. DTB real: 1.048.576 bytes, un intervalo de RAM y una reserva incorporada para el arranque.

| Modo | RAM | Páginas totales | Reservadas | Libres, agotadas y restauradas |
|---|---:|---:|---:|---:|
| ReleaseSmall | 32 MiB | 8192 | 267 | 7925 |
| ReleaseSmall | 64 MiB | 16384 | 267 | 16117 |
| Debug | 32 MiB | 8192 | 302 | 7890 |
| Debug | 64 MiB | 16384 | 302 | 16082 |

| Modo | ELF | Memoria PT_LOAD |
|---|---:|---:|
| ReleaseSmall | 25.096 B | 36.164 B |
| Debug | 1.214.184 B | 179.276 B |

Estos son tamaños de archivo y suma de segmentos cargables, no la RAM total de una VM. 267 páginas reservadas equivalen a 1068 KiB; 1024 KiB son DTB, 44 KiB corresponden al resto del prefijo, incluidos alineamientos. El ELF previo de Hito 02 medía 16.888 B y sus PT_LOAD 23.587 B (ReleaseSmall).

Se observaron NANO_BOOT_OK, NANO_EXCEPTION_OK, NANO_PMM_OK y NANO_TIMER_OK, en orden, con tres IRQ reales. Véase bitácora para los dos primeros intentos fallidos y sus correcciones.

## Referencias

- [Devicetree Specification: flattened format](https://devicetree-specification.readthedocs.io/en/stable/flattened-format.html).
- [QEMU virt: hardware y arranque](https://www.qemu.org/docs/master/system/arm/virt.html).
- [ADR-003: bitmap de memoria física](adr/0003-pmm-bitmap.md).
