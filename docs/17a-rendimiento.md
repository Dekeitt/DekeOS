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
8 MiB (mínimo, almacenamiento y apps); revalidación pendiente. Los microbenchmarks no miden syscalls,
cambio de contexto, discos físicos ni escritura, y no establecen
límites deterministas de latencia. El experimento A/B mide montaje
y lectura VFS en EL1. Los smoke de H16 sí atraviesan la ABI EL0.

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
