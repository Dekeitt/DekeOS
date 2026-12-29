# Hito 32 — Un kernel más ligero

Decisiones en el [ADR 0033](adr/0033-strip-rendering.md). Se comparan `main`
(`f8bc866`, hito 31) y esta rama. ReleaseSmall, 32 MiB, QEMU TCG: las instrucciones
son del invitado, no ciclos de una placa.

| | Antes | Ahora | |
|---|---:|---:|---:|
| RAM en uso con el escritorio abierto | 556 KiB | 288 KiB | −48 % |
| Instrucciones de arranque | 368.016 | 250.898 | −32 % |
| Arranque con `-append log` | 368.016 | 274.431 | −25 % |
| Sesión completa de prueba, con `log` | 660.108 | 543.869 | −18 % |
| Bytes por la serie hasta la primera pantalla | ≈3.500 | 28 | |

A 115.200 baudios, 3.500 bytes tardan unos 300 ms. QEMU no simula esa espera; es
una estimación para una placa con puerto serie real.

## Qué ha cambiado

- **Pintar por franjas.** El kernel guarda las órdenes y las pinta en 24 filas cada
  vez: 78 páginas de dispositivo pasan a 11.
- **No repintar.** Los paneles eran un marco relleno con otro relleno encima; ahora
  son cuatro líneas y un cuerpo. Traer una ventana al frente pinta 11.236 píxeles
  en vez de 37.120.
- **No borrar 1 MiB al arrancar.** Quien entrega una página ya la limpia.
- **Arrancar en silencio.** `-append log` muestra todo; un error, siempre.
- **Texto y DTB.** Los píxeles de cada letra salen de una tabla; los nombres del DTB
  se leen de cuatro en cuatro bytes y los repetidos no se vuelven a comparar.

## Tiempos de dibujo

Mediana de tres sesiones, en dos rondas alternadas. Pintar, transferir y publicar:

| | Antes | Ahora |
|---|---:|---:|
| Primera pantalla | 1,53 y 1,74 ms | 1,78 y 1,89 ms |
| Traer una ventana al frente | 0,34 y 0,31 ms | 0,27 y 0,32 ms |
| Escribir una letra | 0,20 y 0,21 ms | 0,21 y 0,21 ms |

La primera pantalla tarda algo más: son diez transferencias en vez de una. En las
demás pantallas la diferencia queda dentro del ruido.

## Verificación

- 137/137 pasos en Small y 136/136 en Debug, con 134 pruebas nativas. Capturas
  idénticas píxel a píxel a la imagen esperada.
- 300 fotogramas aleatorios por franjas, con basura previa en el búfer, iguales a
  pintarlos de una vez.
- En Debug y en las autopruebas el hueco del DTB queda lleno de `0xa5`, y todo
  sigue pasando. Otra prueba comprueba que un marco sucio se entrega a cero.
- Sin `log`, la serie contiene exactamente el saludo; con un disco dañado, el error
  se ve.
- Errores introducidos a propósito en franjas, DTB, opción `log` y limpieza al
  entregar: nueve de nueve detectados. Quitar la limpieza al *destruir* no lo ven las
  pruebas nativas; ese código no cambia y el kernel lo comprueba al cerrar cada programa.
- Pasos de benchmark de CI en local. NanoBench: de 158 cifras exactas, 75 bajan, 83
  quedan igual y ninguna sube.

## Límites

- La copia completa de la pantalla está en QEMU, no desaparece: el ahorro es de la
  RAM del kernel. Una placa cuya pantalla lea de la RAM la necesitaría entera.
- Solo cambia el escritorio de aplicaciones; el de un proceso y la demo gráfica
  conservan su búfer.
- Un fotograma admite 128 huecos de orden y dos regiones. El compositor cabe; uno
  que dibuje más recibe un error, no una imagen parcial.
- La memoria adjunta a la GPU es menor que el recurso. Funciona en QEMU 8.2.2; otros
  dispositivos VirtIO no están probados.
- El compositor de referencia sin daño preciso, que solo usan los benchmarks, ocupa
  una página más.
