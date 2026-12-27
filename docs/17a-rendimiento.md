# Hito 17a — Medir antes de consolidar

Subfase de H17 (issue #16), motivada por el requisito de rendimiento.
Se mantiene la integración del editor/explorador con FAT16 como siguiente
subfase. La optimización es local a los perfiles que usan FAT16.
No se cambia la ABI, arquitectura objetivo ni seguridad de la escritura.

## Decisión y método

El H16 leía ambas FAT por cada entrada de cadena y repetía las lecturas
del sector de datos cuando el cliente pedía fragmentos pequeños.
Una ventana de montaje conserva un sector por cada FAT (1024 B en pila,
512 B más que antes); sigue comparando cada entrada utilizada. Un tag
de caché en VFS reutiliza el sector ya presente en su scratch de 512 B.
No se reserva otro buffer de datos ni una página PMM. Invalidar al
montar, antes de RMW y ante error de lectura; escribir desde una lectura
fresca, con FLUSH obligatorio. No hay write-back.

El benchmark compila una variante parametrizada sin cachés y otra con
cachés dentro del mismo perfil instrumentado (no el H16 exacto);
comparten driver, BPB, cadena, validación y workload. QEMU virt-8.2,
TCG, Cortex-A53, 1 CPU, 32 MiB para microbenchmark, imagen FAT16
4 MiB RO. Ambos modos verifican los 700 B del archivo fragmentado
byte a byte; los recuentos se comprueban en cada muestra. Se usa
CNTPCT_EL0 con ISB y CNTFRQ para convertir ticks a microsegundos;
no son ciclos de CPU. No hay salida UART durante los intervalos
medidos. Una pareja de calentamiento excluida, 9 parejas alternando
orden, 32 montajes y 128 lecturas completas de 700 B por muestra
y variante. Se publican mediana, mínimo, máximo y muestras.
ReleaseSmall y ReleaseFast se miden por separado. 
La rutina de contador se enlaza únicamente en el perfil instrumentado.
No se añaden benchmarks al perfil normal ni se usa la imagen
instrumentada para medir arranque. Tiempo de arranque externo:
Popen hasta marcador serie, 10 por perfil/capacidad, primer arranque
excluido (9 muestras), 32/64 MiB. Incluye arranque QEMU y transporte
serie; no equivale a arranque en placa física.

## Reproducción

```sh
zig build
zig build storage-image
zig build storage-image -Dstorage-benchmark=true --prefix zig-out/bench-small
zig build storage-image -Dstorage-benchmark=true -Doptimize=ReleaseFast --prefix zig-out/bench-fast
python3 tests/performance.py --minimum zig-out/bin/nano.elf \
  --storage zig-out/bin/nano-storage.elf \
  --small zig-out/bench-small/bin/nano-storage.elf \
  --fast zig-out/bench-fast/bin/nano-storage.elf
zig build apps-image
python3 tests/boot_smoke.py zig-out/bin/nano.elf 8 normal
python3 tests/storage_smoke.py zig-out/bin/nano-storage.elf 8
python3 tests/apps_smoke.py zig-out/bin/nano-apps.elf 8
zig build test --summary all
zig build test -Doptimize=Debug --summary all
```

Solo imágenes temporales RO generadas por el test; comparación SHA-256
antes/después. La CI #76 pasó y detectó una sobrecarga de 16 B de
PT_LOAD en perfiles no instrumentados por compartir sección de código;
corregida separando el ensamblador del contador y añadiendo un smoke de
8 MiB (mínimo, almacenamiento y apps); revalidada en [CI #77](https://github.com/Dekeitt/nano-os/actions/runs/52162452300). Los microbenchmarks no miden syscalls,
cambio de contexto, discos físicos ni escritura, y no establecen
límites deterministas de latencia. El experimento A/B mide montaje
y lectura VFS en EL1. Los smoke de H16 sí atraviesan la ABI EL0.

## Resultados verificados

[CI #77](https://github.com/Dekeitt/nano-os/actions/runs/52162452300), commit `03821ba7f0d0ba18e7d25d665b8bfe124697f79b`:
36 pruebas Python, 73/73 Zig y 97/97 pasos por modo, 48 smoke QEMU
(42 originales más 6 a 8 MiB) y 42 arranques de benchmark.
QEMU 8.2.2 x86_64 TCG, contador a 62,5 MHz.

Microbenchmark, mediana [mínimo–máximo] μs por operación:

| Modo | Operación | Sin caché | Con caché | Reducción mediana |
|---|---|---:|---:|---:|
| Small | Montaje | 455,123 [361,436–497,902] | 126,993 [118,776–171,193] | 72,10% |
| Small | Lectura 700 B | 189,736 [179,795–245,450] | 68,559 [64,482–73,813] | 63,87% |
| Fast | Montaje | 394,695 [388,006–409,791] | 114,997 [106,418–125,849] | 70,86% |
| Fast | Lectura 700 B | 175,965 [157,783–188,543] | 61,149 [50,196–64,161] | 65,25% |

Montaje 14→4 lecturas (-71,43%); lectura del archivo 6→2 (-66,67%).
Smoke de almacenamiento completo (H16→H17a): guardar 26→9,
reinicio 21→7, RO 15→5, montaje corrupto 8→4. Una escritura y un
FLUSH por sesión de guardado, ninguno en las demás. Imagen completa
idéntica a la esperada. El benchmark RO conserva el SHA-256
`1f205916358a2ca1cdef20896b39abdb05232122b25a243621ae067003796d08`.

Tiempo host a marcador serie, mediana [mínimo–máximo] ms:

| RAM | Mínimo | Almacenamiento |
|---|---:|---:|
| 32 MiB | 24,053 [23,174–25,024] | 30,742 [28,785–36,744] |
| 64 MiB | 24,307 [23,655–26,595] | 31,914 [30,025–35,358] |

La primera CI #76 registró 506,050→152,548 μs y 221,913→80,243 μs
en Small y 29,276/38,735 ms de host a marcador (32 MiB). La
variación entre runners demuestra que no deben compararse tiempos
absolutos entre ejecuciones distintas. Conservamos ambos juegos de
muestras, no solo el más favorable: [CI 76 JSON](benchmarks/ci-76.json),
[CI 77 JSON](benchmarks/ci-77.json).

### Huella y prueba con 8 MiB

Los siete perfiles anteriores conservan exactamente ELF y PT_LOAD en
ReleaseSmall. Mínimo 25.120/40.860 B; almacenamiento 57.920/80.108 B
(mismo ELF que H16, +80 B PT_LOAD); Debug almacenamiento
1.436.888/307.532 B. Sin páginas PMM adicionales respecto a H16
(32/64 MiB, siete marcos recuperados).

| Perfil ReleaseSmall | Páginas libres en trabajo | RAM no libre (KiB) |
|---|---:|---:|
| Mínimo idle | 1775 | 1092 |
| Almacenamiento con proceso | 1758 | 1160 |
| Apps, 4 procesos y GPU/input DMA | 1647 | 1604 |

De 2048 páginas totales (8 MiB). La RAM no libre incluye el prefijo
reservado de 1 MiB para DTB, kernel, tablas y recursos; no representa
memoria realmente tocada ni memoria residente del host. En almacenamiento
se recuperan 7 páginas a 1765 libres; en apps se recuperan 103 a 1750
libres, 20 capturas exactas, 26 mensajes y un fallo EL0 aislado.
Los perfiles están separados y no se han probado a 8 MiB en Debug
ni en hardware real; no afirmamos que 8 MiB sea el mínimo absoluto.

## Referencias comparativas (no benchmarks directos)

- [KolibriOS](https://wiki.kolibrios.org/wiki/Main_Page/): PC x86,
  kernel monolítico preventivo inferior a 100 KB y distribución de
  disquete 1,44 MB según la wiki; [instalación](https://docs.kolibrios.org/html/eng/INSTALL.HTML)
  indica 8 MB de RAM y la wiki inglesa 10 MB. Tiene una pila de
  periféricos y red mayor que NanoOS.
- [MenuetOS](https://www.menuetos.net/): x86-64, ensamblador,
  GUI, preempción y SMP; [imagen 1,44 MB](https://www.menuetos.net/download.htm).
  Tamaño de distribución, no comparable con un ELF.
- [FreeRTOS](https://research.freertos.org/Why-FreeRTOS/Why-FreeRTOS):
  kernel RTOS típico de 6–12 KB (fabricante); no representa una
  distribución de escritorio con MMU y aplicaciones aisladas.
- [Zephyr](https://docs.zephyrproject.org/latest/zephyr.pdf):
  RTOS modular para sistemas embebidos, incluye ARMv8-A 64 bits.
  Su plataforma qemu_cortex_a53 permite preparar un futuro workload
  equivalente; no se ha ejecutado Zephyr en este experimento.
- [seL4](https://sel4.systems/performance.html): microkernel con
  métricas de IPC publicadas; [plataformas](https://docs.sel4.systems/Hardware/)
  incluye QEMU ArmVirt y ARMv8-A, útil para un futuro benchmark IPC.
  
No se extrapola entre arquitecturas, configuraciones, ELF y discos,
ni se afirma que NanoOS sea más rápido por tener menos bytes.
Para comparación directa futura, usar mismo host/CPU/TCG, configuración
funcional comparable, mismo formato de tiempos y workload (IPC,
memoria, archivo), y publicar código y muestras.
