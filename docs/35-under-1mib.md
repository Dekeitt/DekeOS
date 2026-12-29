# Hito 33 — Menos de 1 MiB de RAM

Decisiones en el [ADR 0034](adr/0034-execute-in-place.md). Se comparan `main`
(`4dea6dc`, hito 32) y esta rama. ReleaseSmall, QEMU TCG.

| | Antes | Ahora |
|---|---:|---:|
| RAM en uso con el escritorio abierto | 288 KiB | 256 KiB |
| RAM mínima para arrancar | 1.152 KiB | **256 KiB** |
| Instrucciones de arranque | 250.898 | 239.571 |
| Sesión completa de prueba, con `log` | 543.869 | 513.035 |

Los 256 KiB exigen la imagen baja; la normal sigue necesitando algo más de 1 MiB.

```
zig build persistent-low          # escritorio con 512 KiB
zig build persistent-low-image    # solo la imagen
```

## En qué se van los 256 KiB

| | KiB |
|---|---:|
| Kernel: código, constantes, datos y pila de 16 KiB | 112 |
| Páginas privadas de los cuatro programas | 64 |
| Dispositivos: franja de pantalla, órdenes y colas | 44 |
| Tablas de traducción del kernel | 28 |
| Página DMA del disco | 4 |
| Primera página, reservada | 4 |

## Verificación

- 152/152 pasos en Small y 151/151 en Debug, con 136 pruebas nativas. Incluyen el
  escritorio completo con 512 KiB (768 KiB en Debug, cuyo kernel ocupa unos 500).
- Las mismas sesiones —escribir, reiniciar, solo lectura, nota llena y disco dañado—
  pasan con 256 KiB y cero páginas libres. Con la pantalla exacta píxel a píxel.
- Once errores introducidos a propósito, todos detectados. En la primera pasada
  escaparon dos: prestar una página de datos y dejar escribible la imagen al cerrar un
  programa. El segundo tiene ahora una comprobación en el propio kernel.
- Sin la descripción compacta, la imagen baja se detiene con `BOOT ERROR: InvalidHeader`.
- Los pasos de benchmark de CI pasan en local. NanoBench: las 158 cifras exactas quedan
  iguales.

## Límites

- Con 256 KiB no sobra ni una página: cualquier crecimiento exige más. Por eso la
  prueba permanente usa 512.
- A la zona de constantes le quedan 4 bytes para la siguiente página, y al código 128.
- La copia de la pantalla está en QEMU, como en el hito 32.
- La pila de arranque usa 8,1 de sus 16 KiB en Small. En Debug usaba 15,6 y ahora
  tiene 32. Reducir la de Small ahorraría 4 KiB, pero antes hay que medir el peor caso.
