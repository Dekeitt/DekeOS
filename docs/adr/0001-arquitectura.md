# ADR 0001: una sola pieza que se ejecuta desde ROM

Estado: aceptada. Fecha: 2026-12-29.

## Contexto

NanoOS llega al escritorio con 248.210 instrucciones, 86.664 bytes de imagen y 216 KiB de RAM. Sus últimas mejoras ganaban ya muy poco. Lo que queda es estructural: cargar un ELF, crear procesos, copiar mensajes entre ellos, montar FAT16 y pintar en RAM una imagen que luego se copia a la GPU.

## Decisión

### Arranque: ejecutar en el sitio

La imagen es binario plano en la dirección 0 (`-bios`). Una tabla de páginas de 16 entradas (128 bytes, también en flash) separa permisos: flash ejecutable y de solo lectura, RAM no ejecutable, dispositivos y un hueco sin mapear bajo la pila. El enlazador rechaza cualquier dato inicializado, así que no hay nada que copiar; solo se ponen a cero unos 5 KiB.

Las esperas se solapan: la sesión se lee del disco mientras se prepara la pantalla, y la nota mientras se dibuja el puntero.

### Pantalla: la paleta como memoria

`RESOURCE_ATTACH_BACKING` acepta una lista de tramos, y nada impide que dos apunten a la misma memoria. dekeOS describe así una imagen que no existe:

    filas 0 a 6       banda real de 320×7 donde se dibuja texto
    filas 7 a 38      32 veces la misma línea de color 0
    filas 39 a 70     32 veces la misma línea de color 1 …

`TRANSFER_TO_HOST_2D` con el desplazamiento adecuado rellena cualquier rectángulo de hasta 32 filas. Cuatro colores ocupan 5 KiB en vez de los 300 KiB de la pantalla. Se probó con 4, 8, 16 y 32 filas: 9,00, 8,55, 8,01 y 7,94 ms de mediana hasta el primer fotograma.

El texto se compone con SIMD de dos en dos letras (12 píxeles, tres registros) a partir de una letra guardada por columnas.

Los rectángulos son un vector (x0, y0, −x1, −y1): unir es un mínimo, recortar un máximo y contener una comparación.

### Dispositivos: colas inmóviles

Cada posición de una cola VirtIO usa siempre el mismo descriptor. Pedir algo es rellenar la orden y avanzar un índice. Esto depende de que QEMU complete las peticiones en orden, cosa que VirtIO no garantiza sin negociar `VIRTIO_F_IN_ORDER`: es lo primero que habría que revisar en otro hipervisor o en una placa. (Ya no: desde el [ADR 0004](0004-colas-y-banda.md) se admite cualquier orden.)

Las interrupciones están enmascaradas y solo despiertan a `wfi`. No hay contexto que salvar.

### Disco: la sesión entera

Sectores 0 y 1: dos copias de la sesión, con serie y CRC-32C. Cada nota tiene dos huecos. Guardar escribe la nota en el hueco libre y después la sesión en la copia más antigua. Sin negociar `VIRTIO_BLK_F_FLUSH`, VirtIO obliga a tratar cada escritura terminada como duradera, así que el orden basta.

Una sesión con CRC correcto se valida igualmente: si hiciera fallar al sistema, lo haría en cada arranque.

### Fallos: reiniciar

El único vector instalado salta a `_start`.

## Consecuencias

- Se pierde el aislamiento entre aplicaciones de NanoOS. Es el precio principal, y es deliberado.
- Añadir una aplicación es añadir un archivo y recompilar.
- No hay sistema de archivos: el intercambio pasa por `tools/disk.py`.

## Alternativas descartadas

- **Framebuffer en RAM:** 300 KiB y una copia por píxel.
- **Imagen comprimida:** ocuparía menos en flash, pero obligaría a descomprimir en RAM, que cuesta más memoria que toda la que usa el sistema.
- **Código de 32 bits (Thumb-2):** probablemente más pequeño. No se ha medido; cambiaría la arquitectura objetivo.
- **Leer la nota junto con la sesión:** ahorraría otra espera de disco, pero exige saber de antemano cuál es.
