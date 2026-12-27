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
Verificado por CI, Zig/QEMU no instalados en el entorno local. No se ha comprobado hardware físico, FPS, tiempo de
respuesta ni la interacción humana. No incluye ventanas de procesos
distintos, redimensionado, tipografía, almacenamiento ni permisos por
ventana. Hito 15 podrá conectar aplicaciones por IPC.

Referencia de protocolo: [VirtIO 1.2, OASIS](https://docs.oasis-open.org/virtio/virtio/v1.2/virtio-v1.2.html).

## Resultados medidos (CI #63, 27-12-2026)

[GitHub Actions](https://github.com/Dekeitt/nano-os/actions/runs/52134404787),
commit de código `09cf058210dc671ff280e5859a251bfc92378a70`:
32 Python, 55/55 Zig y 67/67 pasos por modo. 22 arranques QEMU totales
(4 de escritorio); 28 capturas de escritorio exactas, 12 rechazos
de peticiones inválidas y 84 páginas recuperadas por sesión (336 KiB).
También pasan los cinco perfiles anteriores.

| Perfil | ELF ReleaseSmall | PT_LOAD ReleaseSmall |
|---|---:|---:|
| Mínimo | 25120 B | 40860 B |
| Gráfico sin escritorio | 37408 B | 50512 B |
| Escritorio EL0 | 62016 B | 79876 B |

Debug escritorio: ELF 1479008 B, PT_LOAD 329500 B. Memoria libre antes /
durante / después en 32 MiB: ReleaseSmall 7908/7824/7908 páginas; Debug
7847/7763/7847. En 64 MiB: 16100/16016/16100 y 16039/15955/16039.
6 marcos privados (4 hojas + 2 tablas), 78 DMA. No hay cifra de
RAM total mínima, solo memoria dinámica y suma PT_LOAD observadas.

| Evento | Rectángulo (x,y,w,h) | Transferencia (B) |
|---|---|---:|
| Inicial | 0,0,320,240 | 307200 |
| Cursor | 8,32,38,36 | 5472 |
| Foco A | 18,49,279,161 | 179676 |
| Arrastre | 18,49,192,128 | 98304 |
| Tab | 42,61,255,149 | 151980 |
| Enter | 127,94,170,116 | 78880 |
| Q | 42,61,255,149 | 151980 |

Las seis actualizaciones transfieren 666292 B frente a 1843200 B de
seis pantallas completas (-63,85% de bytes de región; no mide el tráfico
total del bus ni tiempo de CPU). Cursor -98,22%.

![QMP: ventanas tras arrastre y cambio del indicador](capturas/hito-14-qemu.png)

PNG real, 1100 B, idéntico en ReleaseSmall y Debug; SHA-256 de los
píxeles RGB de la fase 6:
`06e9b0d90f4eeb644c3e68a5bc8861c76c0f0723f8ab18e8e9a472e2987b05bf`.

CI #62: la primera ejecución falló por whitelist del script de embebido;
55 nativas pasaron, corregido antes de #63. Faltan latencia medida,
pruebas humanas, IRQ de entrada, integración de aplicaciones IPC y
validación física. Los paneles y títulos son geométricos de prueba.
