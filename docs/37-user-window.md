# Hito 35 — Ventana propia para las aplicaciones y 28 KiB menos

Decisiones en el [ADR 0036](adr/0036-user-window-ttbr1.md). Se comparan `main`
(`691ff88`, hito 34) y esta rama. ReleaseSmall, QEMU 8.2.2 con TCG.

| | Antes | Ahora |
|---|---:|---:|
| RAM en uso con el escritorio abierto | 244 KiB | **216 KiB** |
| Mínimo que arranca en QEMU | 248 KiB | **216 KiB** |
| Páginas privadas de las cuatro aplicaciones | 16 | 9 |
| Tablas por proceso | 2 páginas | 1 página + 128 bytes |
| Instrucciones de arranque | 279.551 | 272.112 |
| Sesión completa de prueba | 537.380 | 514.030 |

Las instrucciones se cuentan con el mismo complemento de QEMU y con el registro serie
activo.

## De dónde salen los 28 KiB

- **16 KiB**: una tabla menos por aplicación. El kernel se queda en `TTBR0`; cada
  aplicación tiene su ventana en `TTBR1`, tan pequeña (32 MiB) que la CPU empieza el
  recorrido en el nivel 2 con una raíz de 128 bytes.
- **12 KiB**: compositor, calculadora y explorador gastaban una página en 8 bytes de
  datos. Ahora van en los últimos 64 bytes de su página de pila. El editor guarda la
  nota entera y conserva la suya.

```
página de pila          0x…fe1fe000                          0x…fe1ff000
 [ guardia ] [ ←──────────── pila, 4.032 bytes ──── SP | datos ] [ hueco ]
```

La pila crece alejándose de los datos. Si se desborda choca con la guardia, igual que
antes; si se desborda un dato por arriba, choca con el hueco.

## Qué ve distinto un programa

Las direcciones pasan de `0xc0000000` a `0xfffffffffe000000`; la separación entre
código, datos y pila no cambia. Un ELF enlazado para la dirección antigua se rechaza al
cargarlo. Las syscalls y sus números son los mismos.

## Aislamiento

- EL0 solo puede nombrar los 2 MiB de su tabla. Una dirección del kernel, de un
  dispositivo o física se rechaza sin buscarla en ninguna lista.
- Sin proceso activo, `TTBR1` apunta a una raíz vacía con ASID 0. Antes la ventana
  desaparecía al volver a la raíz del kernel; el efecto es el mismo.
- Las tablas del kernel ya no se copian en cada proceso.
- Las comprobaciones con `AT` de cada proceso, incluida la memoria de los demás, siguen.

## Verificación

- 160/160 pasos en Small y 159/159 en Debug, con 142 pruebas nativas.
- Sesiones completas con 216, 224, 256 y 512 KiB, y 32 y 64 MiB. Las capturas siguen
  siendo exactas píxel a píxel.
- Los diez pasos de benchmark de CI pasan en local. NanoBench no encuentra ninguna
  cifra exacta peor. Avisó de tiempos de pintado; al repetir las dos versiones
  alternadas no hay diferencia sistemática.
- Quince errores introducidos a propósito: catorce detectados. En la primera pasada se
  escapó no borrar la raíz de un proceso retirado; ahora el kernel lo comprueba al
  reutilizarla.

## Límites

- El error no detectado quita la comparación entre la raíz publicada y su dueño. Solo
  saltaría con la memoria del kernel ya dañada, y ninguna prueba lo provoca.
- Con 216 KiB no sobra ninguna página, y quedan 12 bytes en la del código del kernel.
- La pila de tres aplicaciones baja de 4.096 a 4.032 bytes.
- Medido solo en QEMU. En hardware real el recorrido de tablas tiene un nivel menos,
  pero no se ha medido su efecto.
