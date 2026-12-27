# Hito 14 — Escritorio y gestor de ventanas EL0

## Objetivo

Un perfil gráfico interactivo, original y separado: `nano-desktop.elf`. Un
programa ELF estático en EL0 decide el orden de las ventanas y los píxeles
que se deben redibujar; EL1 controla el hardware y admite solo rectángulos
validados. Dos paneles geométricos de demostración, no aplicaciones distintas.

```text
 teclado + ratón (VirtIO Input)     VirtIO GPU 2D
          | eventq0 cada uno            ^ transfer + flush
          v                             |
   EL1: espera por tick -> SVC 12   raster + DMA
          |                             ^
          v                             | SVC 10/11
   EL0: modelo de foco, drag, z-order, cursor
        compositar solo unión de las zonas modificadas
```

## Ejecutar

Con Zig 0.15.2 y QEMU 8.2 compatible (`virt-8.2`, backend gráfico local):

```sh
zig build desktop
zig build desktop-image
zig build test --summary all
zig build test -Doptimize=Debug --summary all
```

Ratón: clic para traer al frente, arrastrar por banda superior, botón del
extremo derecho para cerrar. Teclado: Tab cambia foco, Enter cambia el
indicador, Q cierra la ventana activa, R reabre ambas, Esc sale del
compositor y vuelve al núcleo en espera.

## ABI experimental del perfil

| SVC #0, x8 | x0/x1/x2 | Resultado |
|---|---|---|
| 10 | puntero, cantidad, 0 | cantidad o errno |
| 11 | 0, 0, 0 | número de frame o 0 sin cambios |
| 12 | 0, 0, 0 | evento empaquetado (tipo 16 bits, código 16 bits, valor i32) |

Comando little-endian de 16 bytes: x/y/w/h u16, RGB u32 (hasta 0xffffff),
reservado u32 cero. Máximo 16 comandos y 153600 escrituras de píxel por lote.
Se copia primero todo el lote mediante el traductor/copiador ya existente,
se validan límites, campos y presupuesto, y solo luego se dibuja. No hay
mapeo EL0 del framebuffer, colas ni MMIO. Presentar y esperar retornan
al coordinador EL1 mediante el frame completo y SP_EL0 preservado.
El compositor tiene acceso también a info, write y exit de la ABI básica.

## Memoria y rendimiento

320x240x4 = 307200 B (75 páginas). Una página de cola GPU, una de
teclado y una de ratón: 78 páginas DMA (312 KiB), más las páginas privadas
y tablas del ELF. No hay segundo framebuffer ni un buffer de ventana por
panel. Redibujar fondo y ventanas en orden, recortados al rectángulo
modificado, restaura oclusiones sin copiar la pantalla completa. El cursor
se pinta al final. Las colas tienen 32 eventos de 8 B y se reciclan.
IRQ de entrada aún no habilitada: sondeo al ritmo del reloj de 10 Hz cuando
no hay eventos, WFI con IRQ habilitadas; no se promete latencia interactiva
baja. El estado de ventana permanece en el ELF, no en el kernel.

## Verificación

Pruebas nativas del modelo (foco, arrastre, cierre, límites y reapertura) y
validación de lote. QMP envía eventos reales de teclado y ratón sin UART;
siete capturas a comparar píxel a píxel contra oráculo Python (arranque,
cursor, foco, arrastre, Tab, Enter y Q), comprobar región transferida,
tres peticiones inválidas (rectángulo fuera, puntero EL1, cantidad), salida,
recuperación PMM y un tick posterior. 32/64 MiB y ReleaseSmall/Debug.
La CI es necesaria para confirmar resultados: Zig/QEMU no instalados en
el entorno local. No se ha comprobado hardware físico, FPS, tiempo de
respuesta ni la interacción humana. No incluye ventanas de procesos
distintos, redimensionado, tipografía, almacenamiento ni permisos por
ventana. Hito 15 podrá conectar aplicaciones por IPC.

Referencia de protocolo: [VirtIO 1.2, OASIS](https://docs.oasis-open.org/virtio/virtio/v1.2/virtio-v1.2.html).
