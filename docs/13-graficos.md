# Hito 13 — Framebuffer y VirtIO GPU 2D

## Objetivo y estado
Perfil experimental independiente `nano-gfx.elf`, verificado en [CI #58](https://github.com/Dekeitt/nano-os/actions/runs/52132369069), ReleaseSmall/Debug y 32/64 MiB. Renderizado software original en Zig, sin biblioteca gráfica, MMIO/DMA solo EL1. No es un escritorio ni un gestor de ventanas. No hay Zig/QEMU instalados localmente; las 32 pruebas Python previas pasan y se ha comprobado el oráculo gráfico host.

## Arquitectura

```text
escena original -> Surface (XRGB8888) -> dirty bounding rectangle
                          |                       |
                PMM: framebuffer 320x240          |
                          |                       v
                          +-- DMA -> VirtIO GPU transfer_to_host_2d
                                             -> resource_flush
                                             -> scanout 0 (QEMU)
```

- Rasterizador puro: dimensiones 1..2048, stride en píxeles hasta 4096, capacidad verificada; XRGB8888 little-endian (u32 0x00RRGGBB). Rectángulos semiabiertos, coordenadas i32, ampliación a i64 antes de sumar, padding de fila no modificado. Punto, relleno, líneas Bresenham con clipping (Cohen-Sutherland, productos i128, límite defensivo 8 intersecciones), copia solapada estilo memmove con recorte simultáneo. Sin asignación por píxel. Dirty es unión rectangular acotada, se limpia solo tras confirmar transferencia y flush.
- Escena geométrica original con pocos glifos propios 5x7, dos estados. No reproduce interfaz de otro SO.
- Perfil de plataforma QEMU `virt-8.2`, `-global virtio-mmio.force-legacy=false -device virtio-gpu-device`. Cuatro páginas de transportes MMIO (32 slots × 0x200, base 0x0a000000) solo mapeadas en este perfil, permiso Device EL1, comprobación contra RAM/reservas, buscar magic/DeviceID 16/versión moderna 2. No es descubrimiento general por DTB.
- VirtIO 1.2 MMIO: reset/ACK/DRIVER, negociar solo VERSION_1, FEATURES_OK, configurar cola split 0 de dos entradas, DRIVER_OK. Una petición en vuelo, cadena descriptor solo lectura + respuesta escribible, índices usados/longitudes/ID/fence comprobados, barreras DSB SY; sondeo acotado y IRQ GPU no habilitada. QEMU TCG y DMA coherentes del perfil; sin soporte de IOMMU, PCI, SMP, memoria no coherente, GPU física, 3D, cursor ni hotplug.
- GET_DISPLAY_INFO, CREATE_2D (formato B8G8R8X8_UNORM), ATTACH_BACKING un tramo contiguo, SET_SCANOUT 0. Cada región: TRANSFER_TO_HOST_2D con offset desde x/y/stride y RESOURCE_FLUSH, respuesta fence. Liberación: deshabilitar scanout, DETACH_BACKING, UNREF, reset confirmado y scrub/free PMM. Si reset no confirma, fail-stop sin reciclar DMA. Sondeo no implica garantía temporal. No incluir la imagen en kernel mínimo.

## Presupuesto y funcionamiento

| Recurso | Bytes |
|---|---:|
| Framebuffer 320×240×4 | 307200 (75 marcos; 300 KiB) |
| Cola y buffers DMA | 4096 (1 marco) |
| Dinámica total | 311296 (76 marcos; 304 KiB) |
| Segunda fase: rect (216,120,80,40) | 12800 transferidos; 3200 píxeles |

Actualización teórica 24 veces menor que la completa (307200/12800), ahorro de 95,83% de bytes de píxel transferidos en este escenario. No es rendimiento/latencia/FPS medidos ni coste de bus completo. Solo un framebuffer, sin doble buffer. El usuario envía `n` por serie para segunda fase, `q` para liberar GPU y framebuffer; entre ambos espera por tick WFI (no teclado de GPU ni compositor). Las pruebas usan QMP.

```sh
zig build graphics
# n en consola serie: actualización
# q: retirada y vuelta a idle; Ctrl+C cierra QEMU
zig build graphics-image
# zig-out/bin/nano-gfx.elf
zig build test --summary all
```

## Verificación
Tres pruebas Zig del rasterizador: geometría/stride/overflow/padding, líneas extremas, copias solapadas/recortadas. Prueba QEMU en 32/64 MiB ReleaseSmall/Debug: GPU real emulada, primera captura por QMP screendump, segunda tras actualización, comparación de los 76800 píxeles de ambas fases con oráculo Python independiente, exactamente 3200 cambios, eventos y bytes de región, 11 comandos fence, 76 páginas recuperadas y una IRQ posterior. Captura PNG de QEMU en log base64 para inspección (32 MiB). Se mantienen 14 arranques anteriores; añadir 4. CI #58: 32 Python, 52/52 Zig y 56/56 pasos por modo; 18 arranques QEMU (14 anteriores + 4 gráficos). Las ocho capturas (dos fases por arranque) coinciden con todos los 76800 píxeles del oráculo. Las cuatro actualizaciones parciales cambiaron exactamente 3200 píxeles; en cada arranque 11 comandos completados con fence, 76 páginas recuperadas e IRQ posterior confirmada. Dirección MMIO GPU detectada 0x0a003e00. SHA-256 RGB fase 1: `80b85cdd79533039f982d9c6624cb6e5d27591eacf00469ba66efc7c25ed8403`; fase 2: `b86889e9f7db3524b236932c1c1262c59d2a7b6ee5fb07553e6ca4424ad35197`.

### Captura real

![Captura QMP de NanoOS, fase 2](capturas/hito-13-qemu.png)

PNG de 1781 B extraído literalmente de la salida base64 de CI en los dos arranques de 32 MiB (idénticos). No es un mockup ni una imagen generada por el oráculo. SHA-256 del PNG `998ef9873da39ad57660f15fed861355d0a7ad7762a94510aaaac5ba81c95b0e`. Conservar el PNG como blob binario, no leerlo/escribirlo como UTF-8.

| Perfil | ELF ReleaseSmall | PT_LOAD ReleaseSmall | ELF Debug | PT_LOAD Debug |
|---|---:|---:|---:|---:|
| Mínimo | 25.120 B | 40.860 B | 1.243.032 B | 193.876 B |
| Probe | 82.712 B | 102.640 B | 1.492.896 B | 336.452 B |
| Shell | 66.120 B | 83.628 B | 1.393.104 B | 284.244 B |
| IPC | 57.912 B | 80.220 B | 1.398.512 B | 289.420 B |
| Gráfico | 37.408 B | 50.512 B | 1.334.800 B | 240.044 B |

Los cuatro perfiles previos no crecen en ReleaseSmall. Perfil gráfico incluye únicamente su función de demostración, no shell/IPC completos. Añade una tabla de MMU (7 frente a 6); cuatro hojas del bus MMIO se mapean solo aquí.

| Marcos PMM libres (gráficos) | ReleaseSmall 32 MiB | ReleaseSmall 64 MiB | Debug 32 MiB | Debug 64 MiB |
|---|---:|---:|---:|---:|
| Antes/después | 7915 | 16107 | 7868 | 16060 |
| Durante 76 páginas GPU/FB | 7839 | 16031 | 7792 | 15984 |

Se registraron regiones y comandos transferidos, no FPS, latencia ni tráfico completo de DMA. El paso de instalación graphics-image ni una terminal humana se probaron en CI (se construye/arranca directamente el mismo ELF). No se prueba hardware físico, sesión humana ni paso de instalación en CI.

## Referencias de interfaz
- [OASIS VirtIO 1.2](https://docs.oasis-open.org/virtio/virtio/v1.2/virtio-v1.2.html), §4.2 (MMIO), §2.7 (split virtqueue), §5.7 (GPU 2D).
- [QEMU monitor screendump](https://www.qemu.org/docs/master/system/monitor.html).
- [QEMU virt](https://www.qemu.org/docs/master/system/arm/virt.html). Se fija la configuración virt-8.2 en el proyecto; las direcciones no son portables a hardware ARM arbitrario.
