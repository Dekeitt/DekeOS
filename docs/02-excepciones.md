# Hito 02 — Excepciones, GICv2 y temporizador

## Objetivo

Dar al núcleo un mecanismo para recuperar el control de la CPU: si la instrucción actual genera una excepción o un periférico solicita atención, NanoOS debe saber por qué ocurrió, preservar el estado y, si es seguro, continuar. La planificación preventiva, los fallos de página y SVC se apoyarán después en este mecanismo.

Los vectores, el despacho, el GICv2 y el temporizador se implementan en esta etapa. No hay aún MMU, asignador, tareas de usuario, SMP ni controlador de entrada interactivo.

## 1. Excepciones de AArch64

Una excepción es una transferencia controlada de ejecución a un nivel privilegiado. Las categorías de ARM son síncrona (por ejemplo BRK o fallo de memoria), IRQ, FIQ y SError. La CPU guarda la dirección de retorno y el estado en **ELR_EL1** y **SPSR_EL1**; **ESR_EL1** describe la causa de excepciones síncronas y **FAR_EL1** contiene una dirección solo para las clases en que es válida.

VBAR_EL1 apunta a una tabla **alineada a 2048 bytes**, formada por instrucciones, no punteros. Contiene 16 entradas de 128 bytes.

| Origen | Síncrona | IRQ | FIQ | SError |
|---|---:|---:|---:|---:|
| EL actual, SP0 | 0x000 | 0x080 | 0x100 | 0x180 |
| EL actual, SPx | 0x200 | 0x280 | 0x300 | 0x380 |
| EL inferior AArch64 | 0x400 | 0x480 | 0x500 | 0x580 |
| EL inferior AArch32 | 0x600 | 0x680 | 0x700 | 0x780 |

La CPU arranca en EL1h (usa SP_EL1). Solo las entradas 4 y 5 pueden retornar: la prueba BRK y la IRQ del temporizador. Las otras entran al diagnóstico fatal y detienen el núcleo, no se reanudan a ciegas. El arranque conserva desactivadas las interrupciones hasta que los vectores y el GIC están preparados.

**vectors.S** alinea las entradas; el linker comprueba alineación y tamaño. **cpu.S** escribe VBAR_EL1, ejecuta ISB y lee el registro para confirmar el valor real.

## 2. Contexto de excepción

Una llamada C normal puede modificar los registros caller-saved. Una interrupción puede ocurrir en cualquier instrucción, por lo que un manejador debe proteger también esos registros. Guardamos el estado en la pila de EL1 antes de llamar a Zig.

| Offset (bytes) | Tamaño | Campo |
|---:|---:|---|
| 0–247 | 248 | X0–X30 |
| 248–255 | 8 | Número de vector |
| 256–271 | 16 | ELR_EL1, SPSR_EL1 |
| 272–287 | 16 | ESR_EL1, FAR_EL1 (diagnóstico) |
| 288–303 | 16 | FPCR, FPSR |
| 304–815 | 512 | Q0–Q31 (SIMD/FP) |
| **Total** | **816** | Múltiplo de 16 bytes |

El tipo extern struct Frame de Zig y los offsets del ensamblador tienen comprobaciones de compilación. No se guarda SP como campo aparte porque el SP_EL1 original es el SP al salir de la reserva de 816 bytes. Al volver restauramos estado de FP/SIMD, registros generales, ELR/SPSR y SP; ERET realiza la transición de estado.

No es aún un contexto de proceso: faltarán SP_EL0, identidad del espacio de direcciones, política de FP/SIMD y mecanismos de concurrencia cuando introduzcamos EL0 y multitarea. No permitimos excepciones anidadas en esta etapa.

## 3. Excepción deliberada

~~~mermaid
flowchart TD
    A["kernel_main: instalar VBAR"] --> B["nano_exception_probe<br/>X9/X10 y Q0/Q31 con valores conocidos"]
    B --> C["BRK #0x4e41"]
    C --> D["Vector 4<br/>salvar contexto de 816 bytes"]
    D --> E["Zig: comprobar EC 0x3c, inmediato, ELR y estado armado"]
    E -->|correcto| F["Mostrar ESR, ELR, FAR, SPSR<br/>ELR += 4"]
    E -->|inesperado| X["Diagnóstico fatal; detener"]
    F --> G["Restaurar contexto y ERET"]
    G --> H["Comprobar registros de prueba"]
    H --> I["NANO_EXCEPTION_OK"]
~~~

Solo se acepta la instrucción BRK exacta incluida en nano_exception_probe, y solo durante la prueba. En general no se debe sumar 4 a ELR: sería incorrecto para fallos que deban reintentarse o instrucciones de otro tipo. FAR se muestra como estado de diagnóstico en bruto; no describe un acceso de memoria válido para BRK.

Los valores conocidos de registros generales y SIMD antes y después del BRK comprueban un subconjunto del estado restaurado. Los 31 registros de propósito general y los 32 SIMD se guardan por código explícito; la prueba no demuestra individualmente cada valor.

## 4. Controlador GICv2

El Generic Interrupt Controller separa dos responsabilidades: el distribuidor (GICD) activa, prioriza y dirige las IRQ, y la interfaz de CPU (GICC) comunica la IRQ al procesador y permite reconocerla y finalizarla.

| Elemento | Dirección o número (QEMU virt-8.2) |
|---|---|
| GICD (distribuidor) | 0x08000000 |
| GICC (interfaz CPU) | 0x08010000 |
| PPI del temporizador físico de EL1 | INTID 30 |
| UART PL011 | 0x09000000 |

Secuencia:

1. Con las IRQ enmascaradas en la CPU, deshabilitar GICD/GICC y las líneas implementadas.
2. Configurar el PPI 30 como fuente de nivel, prioridad 0x80 y grupo 0 según este perfil sin Secure World.
3. PMR=0xff para aceptar la prioridad; habilitar el PPI y el GIC.
4. Al recibir IRQ, leer GICC_IAR: devuelve un token con INTID y reconoce la fuente.
5. Procesar la fuente, rearmar CNTP para retirar la petición de nivel, ejecutar barrera y devolver el mismo token a GICC_EOIR.
6. Los INTID especiales 1020–1023 no corresponden a una IRQ normal: no se escribe un EOI para ellos.

No habilitamos UART, PCI, red ni otras IRQ. Una interrupción que no sabemos tratar se diagnostica como fatal.

## 5. Reloj del sistema

ARM incluye un contador de sistema y comparadores de temporizador. CNTFRQ_EL0 informa de su frecuencia; el temporizador físico accesible desde EL1 se programa mediante CNTP_TVAL_EL0 y CNTP_CTL_EL0. La tasa prevista es de 10 Hz (10 ticks por segundo, aproximadamente 100 ms entre expiraciones). Se calcula el intervalo como CNTFRQ / 10, y se valida que sea positivo y representable como entero de 32 bits con signo.

~~~mermaid
flowchart LR
    A["Contador ARM"] --> B["CNTP: expira<br/>ISTATUS=1"]
    B --> C["GICD: PPI 30"]
    C --> D["GICC: IRQ a CPU"]
    D --> E["VBAR + 0x280"]
    E --> F["Salvar contexto<br/>leer IAR"]
    F --> G["Zig: confirmar ISTATUS<br/>rearmar + sumar tick"]
    G --> H["EOIR y restaurar"]
    H --> I["ERET: volver a kernel"]
~~~

El hilo principal entra en WFI (espera de interrupción) hasta que haya tres IRQ. El contador solo aumenta en el manejador si GIC indica INTID 30 y CNTP_CTL confirma ISTATUS. El marcador NANO_TIMER_OK se imprime desde el hilo principal después de recuperar el control, no desde el manejador.

Se rearma el intervalo relativo en cada IRQ: suficiente para tener una señal de planificación inicial, pero introduce deriva por tiempo de atención y no es un reloj de pared exacto. No se ha medido la latencia o la precisión de los ticks. Más adelante podríamos usar CNTP_CVAL con fechas límite absolutas.

## 6. Pruebas y estado

- zig build check: valida ELF, segmentos, entrada y pila; el enlace comprueba la tabla.
- python3 -m unittest discover -s tests -p 'test_*.py': comprueba el oráculo del host con fixtures sintéticos (no son ejecución de NanoOS).
- zig build test: ejecuta el kernel en QEMU y exige que los marcadores lleguen en orden; revisa VBAR, ESR, ELR y SPSR; exige al menos tres IRQ y descarta errores fatales o salidas prematuras.
- zig build test -Doptimize=Debug: mismo recorrido con comprobaciones del compilador, además del objetivo ReleaseSmall.

### Resultado verificado — CI #5

[GitHub Actions #5](https://github.com/Dekeitt/nano-os/actions/runs/52076818941) (commit 96c105852d9274200b19daae96fabaab3d23739e), 2026-12-27. Todos los pasos del job pasaron; siete tests del oráculo host y QEMU con ReleaseSmall y Debug.

```text
ELF OK: AArch64, entry=0x40080000, archivo=16888 bytes, memoria PT_LOAD=23587 bytes
NanoOS 0.1 | AArch64 / Zig
CPU: EL1; BSS: OK
NANO_BOOT_OK
VECTORS: VBAR=0x0000000040080800
EXC: BRK slot=4 ESR=0x00000000f2004e41 ELR=0x0000000040081090 FAR=0x0000000000000000 SPSR=0x00000000600003c5
NANO_EXCEPTION_OK
GICv2: timer INTID=30
TIMER: frequency=62500000 Hz, rate=10 Hz
TIMER: IRQ count=3
NANO_TIMER_OK
SMOKE OK: EL1, BRK/ERET, contexto e IRQ de temporizador (3 ticks).
```

| Configuración | Archivo ELF | Memoria PT_LOAD | Resultado |
|---|---:|---:|---|
| ReleaseSmall | 16.888 B | 23.587 B | Éxito |
| Debug | 1.162.048 B | 147.644 B | Éxito |

La frecuencia observada del contador fue 62.500.000 Hz, por lo que CNTP_TVAL se configura con 6.250.000 ticks. La prueba confirma 3 entregas y retornos de IRQ, no la precisión temporal ni el consumo total de RAM. Debug tiene código y metadatos de depuración adicionales y no se utiliza para medir el objetivo de tamaño.

## 7. Limitaciones

- Solo QEMU virt-8.2, AArch64, CPU único, GICv2, sin Secure World ni EL2.
- Los registros MMIO se fijan al perfil; antes de soportar hardware se leerá el DTB.
- No hay protección MMU, manejo de fallos de memoria, EL0, temporización de precisión, ni aislamiento de procesos.
- El contexto completo privilegia la corrección inicial a costa de 816 bytes de pila por excepción; se medirán alternativas, sin eliminar estado necesario.
- El driver UART por sondeo no se utiliza en la IRQ normal; el diagnóstico fatal sí imprime por serie y espera indefinidamente.
- FIQ, SError y debug asíncrono siguen enmascarados. Los vectores no soportados no retornan.

## Referencias

- [Arm: Exception model, tabla de vectores](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/Learn%20the%20Architecture/Exception%20model.pdf).
- [Arm: Generic Interrupt Controller Architecture Specification v2](https://documentation-service.arm.com/static/5f8ff21df86e16515cdbfafe).
- [Arm: Generic Timer](https://documentation-service.arm.com/static/66c4754f32f35b31ceb317ff).
- [QEMU 8.2.2: mapa y conexión GIC/temporizadores de virt.c](https://github.com/qemu/qemu/blob/v8.2.2/hw/arm/virt.c).
- [AAPCS64](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst).

> Evolución posterior: [Hito 29](29-context-switch.md) reduce el frame a 352 B. El kernel no usa SIMD salvo q0–q3; q4–q31, FPCR y FPSR se conservan en los registros y se cambian al entrar otro contexto.
