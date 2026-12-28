# Hito 11 — Shell de usuario y catálogo de programas

## Objetivo y estado

Primera interacción humana con NanoOS, sin aumentar las dependencias del kernel mínimo. Verificado con Zig 0.15.2 y QEMU en [CI #49](https://github.com/Dekeitt/nano-os/actions/runs/52129172128), ReleaseSmall y Debug, 32/64 MiB. Las imágenes de usuario son ELF estáticos y originales, construidos en ReleaseSmall incluso si el kernel se compila en Debug.

| Perfil | Comando | Contenido |
|---|---|---|
| Mínimo | `zig build run` | Arranque y espera de IRQ; sin shell |
| Autopruebas | `zig build test` | Probes previos y prueba interactiva automatizada |
| Interactivo | `zig build shell` | Kernel, RAM disk, ELF shell y ELF demo |
| Imagen interactiva | `zig build shell-image` | Instala `zig-out/bin/nano-shell.elf` |

## Arquitectura

```text
 [Terminal serial] <-> PL011 (MMIO, EL1)
                           |
                  SVC #0 / ERET + copias validadas
                           |
         +-----------------+-----------------+
         | kernel: PMM/MMU, VFS, reaper, IRQ  |
         | catálogo fijo: demo.elf en RO     |
         +-----------------+-----------------+
                           |
               rama EL0 temporal con W^X
                           |
                  shell.elf o demo.elf
```

La shell no lee MMIO ni tablas de páginas. Utiliza read(fd=0), write(fd=1), la ABI de archivos anterior y dos operaciones nuevas. El kernel reconoce el rol del contexto y concede stdin, list y exec solo a la shell. Demo no obtiene esa capacidad. El VFS se mantiene en RAM entre contextos y se inicia con /welcome.txt de solo lectura.

| x8 | Operación | Argumentos x0, x1, x2 | Resultado |
|---:|---|---|---|
| 5 | read stdin | 0, puntero RW, longitud (0..256) | bytes o -11 EAGAIN sin datos (desde H26, tras dormir como máximo un tick) |
| 6 | list | índice ordinal, puntero RW, capacidad (0..32) | longitud del nombre sin barra inicial ni NUL; 0 al final |
| 7 | exec | puntero al identificador, longitud (1..32), reservado | -2 nombre no catalogado; éxito termina contexto actual |

La entrada PL011 es no bloqueante. Antes de consumir RX se comprueban todas las páginas RW; el sondeo de EL1 está acotado y no espera. FIFO, errores RX y mensajes parciales están acotados; no hay IRQ de recepción. El cliente sondea en EL0: esto evita bloquear EL1 pero consume CPU mientras espera. El futuro scheduler EL0 y las esperas por eventos deben resolverlo. No se publica una dirección de entrada aportada por usuario: exec solo reconoce bytes exactamente iguales a "demo". Se conserva la ABI experimental v1.

## Comandos
- `help`: lista de comandos.
- `ls`: nombres de raíz del VFS.
- `cat /welcome.txt`: abre, lee hasta EOF y cierra; los errores no detienen la shell.
- `sysinfo`: versión ABI, ticks y máximo de E/S.
- `run demo`: reemplaza la shell por un ELF independiente que imprime un mensaje y devuelve 7.
- `exit`: termina y libera la shell; el kernel vuelve a esperar IRQ. No apaga QEMU.

El editor usa 96 bytes de línea, acepta ASCII imprimible y espacio, CR/LF/CRLF, BS/DEL; ignora otros controles. Desborde: descarta la línea completa hasta fin de línea, sin ejecutar prefijos. No hay historial, comillas, pipes, variables ni Unicode. Cat muestra el contenido sin interpretar comandos; los únicos datos de serie iniciales provienen del archivo de bienvenida.

## Ejecución sin fork ni procesos simultáneos

```text
 shell (EL0)
      | exec("demo")
      v
 EL1: cierre handles -> desvincular rama -> TLBI -> limpiar y liberar
      |
      v
 demo (EL0) -> exit 7
      |
      v
 EL1: mismo reaper, verifica recuperación exacta
      |
      v
 shell nueva (EL0) -> prompt
```

El catálogo es distinto del VFS; `ls` no muestra demo. Sin carga de ejecutables arbitrarios ni escrituras persistentes. Se reinicia la shell desde su imagen, sin preservar historial. La demo deja intencionalmente un FD abierto para probar el reaper (también verifica que stdin, list y exec le son denegados). Si falla demo se imprime ESR y se vuelve a iniciar shell; si falla shell se detiene operativamente. Los mensajes de diagnóstico de EL1 se intercalan con la consola de usuario.

## Pruebas y coste

`zig build test` añade tres tests nativos del editor/parser y dos del despacho con disco real/backend simulado; las nuevas pruebas seriales ejecutan help, ls con backspace, cat válido e inválido, argumentos erróneos, desconocido, overflow, sysinfo, run inválido, dos demos y exit. Comprueban cinco contextos secuenciales, status 7, contabilidad PMM exacta, un FD cerrado por demo, IRQ y cero handles restantes. ReleaseSmall y Debug, 32/64 MiB. Se conservan las pruebas anteriores. Las 32 pruebas Python previas pasan localmente; no hay Zig/QEMU instalados localmente. CI #49: 32 Python, 47/47 tests Zig y 40/40 pasos por modo, 10 arranques QEMU en conjunto (seis anteriores y cuatro interactivos).

| Perfil | ELF ReleaseSmall | PT_LOAD ReleaseSmall | ELF Debug | PT_LOAD Debug |
|---|---:|---:|---:|---:|
| Mínimo | 25.120 B | 40.860 B | 1.242.720 B | 193.876 B |
| Probe | 82.712 B | 102.468 B | 1.491.184 B | 335.436 B |
| Shell | 66.120 B | 83.400 B | 1.387.328 B | 283.244 B |

| Shell: marcos PMM libres | ReleaseSmall 32 MiB | ReleaseSmall 64 MiB | Debug 32 MiB | Debug 64 MiB |
|---|---:|---:|---:|---:|
| Antes/después | 7908 | 16100 | 7859 | 16051 |
| Shell activa (7 marcos) | 7901 | 16093 | 7852 | 16044 |
| Demo activa (6 marcos) | 7902 | 16094 | 7853 | 16045 |

En cada sesión: tres shell y dos demo, cinco reapers, dos exit 7 y exit 0 final. Se recuperan 28 KiB de marcos por shell y 24 KiB por demo, sin coexistencia; los dos FD intencionalmente abiertos por demo se cierran y quedan cero handles. El perfil mínimo ReleaseSmall no crece respecto al hito 10; el perfil interactivo ocupa 42.540 B adicionales de PT_LOAD frente al mínimo, incluida la imagen embebida de ambos programas. No se ha medido latencia. La CI ejecuta QEMU directamente desde el ELF, no una sesión humana de terminal ni el paso de instalación shell-image.

## Límites
Una CPU, un contexto EL0 activo, VFS temporal con cuatro nodos, sin ejecución desde disco, sin aislamiento multiusuario, sin SMP ni hardware real. No se ha medido latencia de medio físico ni consumo energético. Se propone abordar IPC y bloqueo/eventos en el próximo hito.
