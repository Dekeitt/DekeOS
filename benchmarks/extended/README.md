# NanoBench: servicios, memoria y sistemas adicionales (experimental)

Complementa [invitados históricos](../historical/README.md), no reemplaza los
benchmarks de rendimiento ARM64, RTOS, IPC y kernel existentes. No cambia
el código de producción ni confunde sistemas por arquitecturas distintas.

## Comparación en instrucciones (29-12-2026)

Ejecutada en local porque Actions no arranca trabajos. Son **instrucciones por
operación**, no tiempo. Datos y hashes en
[`results/guest-instructions-20261229.json`](results/guest-instructions-20261229.json).

| Instrucciones por operación | NanoOS | Linux | FreeBSD | UNIX V7 |
|---|---:|---:|---:|---:|
| Llamada mínima al sistema | 209 | 636 | 331 | 218 |
| Abrir y cerrar un archivo | 1.008 | 7.463 | 3.606 | 8.047 |
| Leer 512 bytes | 1.120 | 2.496 | 2.240 | 1.661 |
| Escribir 512 bytes, sin forzar a disco | 1.136 | 6.224 | 68.848 | 2.463 |
| Mensaje de 8 bytes, ida y vuelta | 2.564 | 24.800 | 12.720 | 4.829 |
| Mensaje de 64 bytes, ida y vuelta | 3.240 | 23.824 | 13.232 | 5.165 |
| Crear un proceso y esperarlo | no existe | 217.680 | 304.832 | 18.309 |
| Crear un proceso, cargar un programa y esperarlo | no existe | 782.816 | 1.469.808 | 42.935 |

| RAM mínima probada con éxito | |
|---|---|
| NanoOS, escritorio completo | 216 KiB |
| NanoOS, consola con esta carga | 2 MiB |
| UNIX V7 | 192 KiB (con 128 falla su cargador) |
| Linux genérico de Ubuntu, sin distribución | 80 MiB |
| FreeBSD 14.4 GENERIC | 256 MiB (con 224 no pasa del firmware) |

Cómo leerlo:

- NanoOS, Linux y FreeBSD ejecutan la misma arquitectura. UNIX V7 usa instrucciones de
  PDP-11, de 16 bits: sirve como orden de magnitud, no como carrera.
- NanoOS hace menos en cada operación: archivos en RAM de tamaño fijo, una sola carpeta,
  sin permisos ni usuarios. Linux escribe en RAM; FreeBSD y V7, en su caché de disco.
- El mensaje es una tubería en los otros tres y un buzón del kernel en NanoOS. Todos
  incluyen rellenar o comprobar datos, no exactamente en los mismos puntos.
- Linux y FreeBSD son kernels genéricos con sus protecciones activadas. Uno recortado
  necesitaría menos RAM.
- **No usar los tiempos de QEMU para comparar sistemas.** QEMU vacía su TLB cada vez que
  cambia `TTBR`, y Linux lo cambia en cada llamada: por KPTI y porque el Cortex-A53 no
  tiene PAN. `getpid` pasa de 34,4 a 3,5 µs al quitar las dos cosas con un Cortex-A76.

Para repetirlo, añadir `-icount shift=0` a la orden de QEMU de cada perfil (con
`sleep=off` Linux se queda parado al dormir) y después:

    python3 benchmarks/historical/unix7.py --disk unix_v7_rl.dsk --output v7.json
    python3 benchmarks/extended/instructions.py --nano nano.json --nano-ipc-log ipc.log \
      --linux linux.json --freebsd freebsd.json --unix-v7 v7.json --output tabla.json

`ipc.log` es la consola del `nano-ipc.elf` preparado con `instrument_kernel.py`.

## Perfiles

| Sistema | Ejecución inicial | Métricas que realmente implementa |
|---|---|---|
| NanoOS | QEMU ARM64, demo EL0 aislado con contador habilitado | 9: CPU/memoria, info versión, write cero, syscall inválida, open/close, lectura 16 B y escritura/lectura RAM 512 B |
| Linux mínimo | QEMU ARM64, kernel Ubuntu + initramfs estática sin distro ni red | 27 POSIX + fairness 1/2/4/8 |
| UNIX V7 | SIMH PDP-11, `historical/unix7.py` | 10 servicios, en instrucciones PDP-11 |
| FreeBSD 14.4 | QEMU ARM64 1 vCPU, UFS BASIC-CLOUDINIT, seed y overlay desechables | mismo binario fuente POSIX, compilado en invitado |
| xv6 | QEMU RISC-V, commit exacto del MIT, 1 vCPU | 11: CPU/memoria, getpid, write cero, fork/wait, IPC 8/64/4096 B, open/close y archivo 512 B |
| UNIX V6, MS-DOS multitarea beta, FreeDOS | pruebas nativas del perfil histórico v2 | CPU, memoria y archivo de 512 B, consola/boot |
| CTSS, Multics | perfil histórico | listado de directorio; Multics necesita instancia preparada |
| MINIX 3, QNX Neutrino | **preparación local requerida** | fuente POSIX y colector, compatibilidad aún por validar |
| CP/M, AmigaOS | **preparación local requerida** | programa C portable, CPU/memoria y fichero, importación de prueba sin tiempos |
| Project Oberon | **preparación local requerida** | módulo Oberon CPU/memoria, importación de prueba sin tiempos |

Los RTOS siguen sus campañas existentes. Inventario detallado en
`registry.json`; ninguno de los nuevos invitados se etiqueta como verificado
hasta que exista una ejecución completa con identidad y evidencia. MINIX,
QNX, CP/M, AmigaOS y Oberon no son trabajos de arranque automatizados.
Multics continúa pendiente. No incluir ROM, firmware, SDK o imágenes
proprietarias sin una licencia apropiada.

## Métricas del perfil POSIX

- Cálculo: 1.000.000 iteraciones LCG (449); memoria: 65.024 accesos lógicos
  a 256 palabras de 16 bits (385). Se evita eliminar accesos mediante
  volatile; compiladores y secuencias de instrucciones no son idénticos.
- Calibración: coste de dos consultas consecutivas al reloj, no se resta una
  constante a resultados individuales. API getpid y write(0 B) por lotes;
  getpid puede resolverse por mecanismos de libc, no afirmar siempre trap.
- Apertura/cierre (64), crear/borrar, leer y escribir 512 B y 4096 B;
  fsync por separado. Tras lectura se verifica cada byte. fsync en un
  initramfs no garantiza persistencia; para persistencia real hace falta
  cortar energía/VM y releer el medio en otro arranque. No lo simulamos.
- malloc/free con escritura/lectura y asignación tras liberar huecos de
  tamaños distintos; no mide fragmentación física ni RSS del sistema.
- fork/wait, fork+exec+wait (no es fork solo), fallo de acceso PROT_NONE
  en proceso hijo y verificación de que el padre sigue funcional.
- IPC pipe 8/64/4096 B, ida/vuelta y despertar de hijo en reposo y con tres
  workers de CPU. Wake es latencia observada desde envío hasta lectura:
  incluye IPC y planificación; no es un cambio de contexto aislado.
- Cesión voluntaria sched_yield (no garantiza que haya cambio de contexto).
- Equidad con 1, 2, 4 y 8 procesos: tres ventanas de 200 ms, cuentas crudas,
  índice de Jain; una ventana sin progreso no se convierte en equidad 1.
- Reposo: tiempo CPU del proceso de prueba y tiempo pared de nanosleep.
  No es consumo de todo el invitado ni energía. Las medidas de CPU de QEMU
  en reposo y la latencia exacta del scheduler NanoOS ya están en
  `kernel_campaign.py` / `rtos_latency/run.py`.

Cada métrica usa 32 lotes; primer lote calentamiento, 31 medidas. Se conservan
todas las muestras, unidades, resolución del reloj, p95/p99 y máximo observado.
No se estiman garantías de tiempo real. En xv6 pueden existir muchos lotes de
0 ticks: se conserva el cero como por debajo de resolución, no se usa para
cocientes de velocidad. Las métricas sin soporte se marcan N/A solo cuando
se verifica el motivo; otras fallan. No se asigna cero a sistemas sin adaptar.

## RAM, eficiencia y comparabilidad

`workflow_dispatch` acepta `sweep=true` para intentar memorias configuradas
menores: NanoOS 32/8/4/2 MiB; Linux 512/256/128/64/32; FreeBSD 1024/512/256/128.
Se informa el mínimo **probado exitosamente** para completar esta carga;
un fallo no implica que la RAM sea la causa. No confundir con los 248 KiB
del escritorio optimizado H34 (perfil distinto). Se conserva información
de memoria visible del SO cuando está disponible, no se calcula consumo
global desde memoria asignada. La eficiencia se expresa como iteraciones
CPU por segundo y por **KiB configurado** (no RAM ocupada). No se calcula
si el reloj es por ticks, el tiempo es cero o está bajo resolución.

Los trabajos ARM64 usan TCG, Cortex-A53, 1 vCPU y virt-8.2, pero se ejecutan
en runners independientes y usan firmware, RAM, FS y servicios diferentes.
No producir un ranking global. Para A/B directo, ejecutar los tres perfiles
en la misma máquina, misma versión de QEMU, RAM y medio cuando sea posible
y alternar ejecuciones. KVM o placa requieren hardware acordado. Para
instrucciones deterministas reutilizar los contadores de NanoBench y
sus referencias bare metal; no convertir ns/ticks a ciclos físicos.

## Ejecución y procedencia

Workflow `nanobench-extended.yml` (push relevante y manual) guarda informes,
consolas y hashes, **no** discos ni ejecutables externos. El kernel Linux
es el paquete ARM64 resuelto por apt en el runner; se conserva versión,
hash y configuración. FreeBSD 14.4 UFS BASIC-CLOUDINIT usa NoCloud con `#cloud-config` / `runcmd` y se descarga del
servidor oficial y verifica manifiesto SHA256; firmware local, overlay
desechable, seed NoCloud y sin red. xv6 está fijado al commit
`fa2ddcb7ca87a77af579380a6eafd5aff163b44f`. FreeDOS oficial 1.4 floppy:
se verifica SHA-256 del ZIP y el nombre del disco raíz de arranque;
no atribuir resultados a MS-DOS comercial. Referencias:
- https://download.freebsd.org/releases/VM-IMAGES/14.4-RELEASE/aarch64/Latest/
- https://cgit.freebsd.org/src/tree/libexec/nuageinit/nuageinit
- https://github.com/mit-pdos/xv6-riscv
- https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files/distributions/1.4/
- https://minix3.org/download/ (imagen oficial, comprobar licencia)
- https://www.qnx.com/ (SDK/imagen autorizados, no descarga automatizada)
- https://github.com/fzipp/oberon (emulador de Project Oberon; módulo aún sin prueba nativa)

Para MINIX/QNX: preparar instancia privada, copiar `posix.c` con los
mecanismos autorizados de la VM, compilar y usar una consola local ya
autenticada (sin usuario ni contraseña en los informes):

    cc -std=c99 -O2 posix.c -o /tmp/nb-services
    # Desde host, solo terminal local ya preparada:
    python3 benchmarks/extended/run_guest.py --system minix3 --profile posix-v1 \
      --source 'MINIX 3 exacto + hash de imagen y emulador' --revision "$(git rev-parse HEAD)" \
      --ram-mib 256 --output minix.json --attach-only --prompt '# ' \
      --roundtrip-command /tmp/nb-services -- telnet 127.0.0.1 5555

Sustituir configuración por la real. Si QNX o MINIX no soportan una API, se
debe portar/validar el caso antes de aceptar sus resultados. No se atribuye
tiempo de arranque al tiempo de adjuntar una consola.

CP/M y AmigaOS: sobre copia de disco propia, compilar `legacy.c` con SDK
ANSI C compatible (no garantiza todos los compiladores históricos). La
tarea usa un fichero reservado que no debe existir, lo valida y borra.
Project Oberon: introducir `NanoBench.Mod` en la instancia, compilar con
el compilador del sistema y ejecutar `NanoBench.Run`; capturar Oberon.Log.
La importación requiere los marcadores completos y checksum, guarda hash
del transcript, pero no verifica identidad del SO por sí sola ni inventa tiempos:

    python3 benchmarks/extended/legacy_report.py --system oberon \
      --source 'versión, emulador y hash de imagen' --revision "$(git rev-parse HEAD)" \
      --log guest.log --output oberon.json

Validación local del código: 21 tests de protocolos (9 históricos + 12
extendidos), 27 métricas POSIX y 12 observaciones fairness del host C
funcionales; programa histórico y legado C pasan checksum y archivo.
No es un benchmark de Linux mínimo, FreeBSD ni de ningún invitado.


## Verificación local del 29-12-2026

Pruebas hechas con QEMU TCG 10.0.13 en host x86_64: NanoOS 9 métricas
(32, 8, 4 y 2 MiB), Linux ARM64 Debian 6.12.122-1, FreeBSD 14.4 ARM64
(27 métricas POSIX y 12 observaciones de equidad cada uno), xv6 11 métricas
por ticks, FreeDOS 1.4 seis ejecuciones de la carga histórica. FreeDOS usa
`FREEDOS/BIN/COMMAND.COM`, copiado a raíz y configurado sin instalador.
FreeBSD usa una configuración YAML real, no un script suelto.

Estos son arranques locales, no resultados del runner Ubuntu ARM64 ni de
una placa. El barrido solo NanoOS está completo; 2 MiB es la menor
capacidad probada con éxito para este perfil, no consumo real. Los
perfiles de licencia/preparación manual siguen pendientes. Los flujos
Actions aún no han arrancado; `zig build test` local no está verde.
[Evidencia local](../verification/2026-12-29-local.json).
