# Hito 05 — Heap del kernel

## Por qué otra capa de memoria

El PMM devuelve marcos físicos de 4096 bytes; la MMU ya traduce la RAM disponible por identidad con permisos EL1 RW/NX. El heap permite reservar y liberar objetos con tamaños variables sin desperdiciar un marco por objeto, sin libc y sin modificar tablas de traducción.

~~~mermaid
flowchart TD
    A["Cliente del kernel: alloc(tamaño, alineación)"] --> B["Heap: lista de marcos propios"]
    B --> C["Buscar secuencia de quanta libres"]
    C -->|hay hueco| D["Slice de tamaño solicitado"]
    C -->|no cabe| E["PMM: adquirir marco de 4096 B"]
    E --> F["Comprobar descriptor RW/NX e identidad vía AT/PAR"]
    F --> G["Inicializar cabecera"]
    G --> D
    D --> H["free(puntero inicial)"]
    H -->|marco todavía ocupado| C
    H -->|marco vacío| I["Devolver al PMM"]
~~~

## Diseño de una página

Cada marco tiene una cabecera intrusiva de 80 bytes (1,95% del marco), sin tablas globales de descriptores por página.

| Campo | Bytes |
|---|---:|
| Dirección del marco siguiente | 8 |
| Bitmap de ocupación (256 bits) | 32 |
| Bitmap de inicios (256 bits) | 32 |
| Número de objetos vivos | 8 |
| Total | 80 |

El marco se divide en 256 quanta de 16 bytes; los primeros cinco son la cabecera. Quedan 251 quanta (4016 B) para objetos. Cada solicitud usa ceil(tamaño / 16) quanta; se devuelve un slice de la longitud solicitada. Alineación potencia de dos entre 1 y 2048 B; toda asignación queda al menos alineada a 16 B. El comienzo de cada objeto se ajusta a la alineación absoluta de la página.

~~~text
Marco PMM, 4096 B (esquema, no a escala)
┌───────────┬───────────┬──────────┬───────────┬───────────────┐
│ Header 80 │ A 32 B    │ B 128 B │ C 528 B   │ Huecos libres │
│ bits+link │ 2 quanta  │ 8 quanta │ 33 quanta │ y final       │
└───────────┴───────────┴──────────┴───────────┴───────────────┘
  El tamaño solicitado de A=31 y C=513; los bytes redondeados
  son 32+128+528=688. Los huecos por alineación quedan disponibles.
~~~

Un bit del primer mapa marca cada quantum usado. El segundo identifica el primer quantum de cada objeto. Así se puede liberar un objeto sin un encabezado por objeto, sin tamaño suministrado por el cliente y sin confundir objetos adyacentes. La búsqueda first-fit recorre solo marcos de este heap y salta los quanta ocupados. Dos huecos adyacentes se fusionan implícitamente al limpiar sus bits.

## API y contrato

- heap.alloc(size, alignment) ![]u8: reserva perezosa; los bytes no están inicializados, no se permite tamaño cero. No se asigna ningún marco si la solicitud no cabe en una página o tiene alineación inválida.
- heap.free(ptr) !void: acepta únicamente el puntero inicial de un objeto vivo de este heap. Localiza primero el marco en su lista propia, comprueba los bits, y no dereferencia punteros arbitrarios. Si queda vacío, lo devuelve al PMM y elimina la cabecera de la lista; si falla el proveedor, conserva el objeto y la contabilidad.
- Heap es un valor de control de cuatro palabras (32 B) que no debe copiarse una vez tenga objetos. Un mismo proveedor puede respaldar instancias distintas y cada una reconoce solo sus páginas. El proveedor es de confianza y debe entregar marcos exclusivos y devolverlos sin consumirlos si indica error.
- Solo desde un contexto serializado del kernel, fuera de IRQ. No hay bloqueos ni concurrencia; desde el hito 06, con preempción disponible, los clientes deben enmascarar IRQ antes de usarlo y restaurar el estado adecuado después. No hay redimensionamiento, compactación móvil ni scrubbing automático.

Con esta política se admiten hasta 4016 B con alineación 16 B; alineaciones mayores pueden reducir el máximo. Solicitudes que no caben dentro de un marco devuelven un error explícito incluso si sobra RAM: no se presupone que los marcos físicos adquiridos sean contiguos, ni hay un VMM dinámico todavía. Pilas de varias páginas y objetos superiores al límite necesitarán una política específica antes de usarlos. No se adopta aún std.mem.Allocator: mantener esta API pequeña y transparente evita adaptaciones prematuras.

## Seguridad y coste

Cada página concedida por el PMM se verifica contra su hoja MMU real (Normal, identidad, RW/NX, sin EL0), y contra AT/PAR. Si no corresponde, se devuelve al PMM. La configuración M/C/I/WXN del hito 04 permanece. No se provoca una excepción de ejecución sobre el heap; NX se comprueba por descriptor y WXN, y la escritura por patrones reales.

Liberaciones interiores, desalineadas, ajenas o dobles se rechazan mientras el puntero no represente otra asignación nueva. Un puntero obsoleto cuyo valor numérico coincide con un objeto nuevo no puede distinguirse de un puntero válido; tampoco protege contra corrupción deliberada de cabeceras desde EL1. No es un aislamiento de seguridad entre procesos. No se borran los bytes al liberar/obtener un marco; al introducir objetos que se exponen a EL0 habrá que inicializarlos o limpiar páginas.

La búsqueda es lineal en el número de marcos del heap, con examen acotado de 256 quanta por marco; no hay garantía de tiempo constante ni de latencia real. La fragmentación externa puede impedir una solicitud aunque la suma de huecos sea suficiente. A cambio se eliminan metadatos externos por marco y la reserva inicial de un arena. El arranque normal no ejecuta autopruebas: no tiene clientes del heap todavía y reserva 0 marcos; el linker puede eliminar las funciones sin referencias del ELF normal. El ELF de pruebas ejercita la API completa.

## Pruebas

- Host Zig: tamaños/alineación, potencia de dos, overflow, un marco para tamaños mixtos, fragmentación y fusión implícita, agotamiento, páginas no contiguas, punteros ajenos/interiores, doble liberación, instancias separadas, fallo de release transaccional y secuencia determinista de 600 operaciones.
- QEMU (ELF de pruebas): tres tamaños en un marco; reutilización de hueco y patrones conservados; otro marco completo y un tercer marco en un heap diferente, rechazos de punteros. Agotar físicamente el resto del PMM usando una lista temporal en los propios marcos (sin heap auxiliar), comprobar OutOfMemory del heap y no mutación de contadores, devolver todos los marcos y verificar datos. Finalmente liberar todo y comprobar que el PMM vuelve al contador anterior al heap y ambas instancias están vacías.
- Arranque normal: HEAP_READY con 0 páginas; prueba de integración excluida. El validador del host exige contadores y orden de hitos, con 32/64 MiB en pruebas, ReleaseSmall/Debug; las pruebas previas de MMU, excepciones e IRQ siguen presentes.

## Resultados verificados

[CI #22, commit 8fc5b90](https://github.com/Dekeitt/nano-os/actions/runs/52082970348): success. 17 pruebas Python, 14 pruebas Zig (19/19 pasos del build test en cada modo), seis arranques QEMU. Zig 0.15.2, QEMU virt-8.2.

| Modo | ELF normal | PT_LOAD normal | ELF pruebas | PT_LOAD pruebas |
|---|---:|---:|---:|---:|
| ReleaseSmall | 25.104 B | 39.024 B | 29.224 B | 44.932 B |
| Debug | 1.232.760 B | 188.300 B | 1.267.080 B | 209.364 B |

Frente al hito 04 normal (ReleaseSmall), mismo tamaño de archivo y +192 B de PT_LOAD. Aún no hay clientes de alloc/free en ese binario. 6 marcos MMU en normal y 8 más uno de prueba en el ELF de pruebas.

| Modo / RAM | Marcos libres antes del heap (pruebas) | Marcos agotados adicionalmente | Marcos libres al terminar |
|---|---:|---:|---:|
| ReleaseSmall / 32 MiB | 7915 | 7912 | 7915 |
| ReleaseSmall / 64 MiB | 16107 | 16104 | 16107 |
| Debug / 32 MiB | 7875 | 7872 | 7875 |
| Debug / 64 MiB | 16067 | 16064 | 16067 |

Las tres páginas de heap completan el agotamiento; tras devolver todo, en cada caso pages=0, live=0 y bytes=0. Ejemplo real, ReleaseSmall 32 MiB:

~~~text
HEAP: header=80 quantum=16 max_request=4016 pages=0 free=7915
NANO_HEAP_READY
HEAP: packed=3 peak_pages=3 exhausted=7912 restored=7915 pages=0 live=0 bytes=0
NANO_HEAP_OK
~~~

El arranque normal de 32 MiB conserva 7919 marcos libres (ReleaseSmall) o 7882 (Debug) y no ejecuta la prueba. No se afirma todavía mejora de velocidad, consumo mínimo de un sistema completo ni rendimiento físico.

## Decisión

[ADR-005: heap por bitmaps intrusivos](adr/0005-heap-por-paginas.md)
