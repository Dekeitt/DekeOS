# Hito 08 — Llamadas al sistema

## De EL0 a EL1

Un programa no toca MMIO ni memoria del kernel; solicita una operación mediante SVC. La CPU guarda el PC siguiente (ELR_EL1) y PSTATE (SPSR_EL1), usa SP_EL1 y vector 8. El frame de 816 bytes conserva GPR, FP/SIMD y registros de diagnóstico.

```mermaid
flowchart TD
    A["EL0: x8=id, x0..x5=args"] --> B["SVC #0, vector 8"]
    B --> C["EL1: validar ESR/ELR/SPSR y contexto"]
    C --> D["Dispatcher ABI puro Zig"]
    D --> I["info: dato escalar"]
    D --> W["write: validar y copiar buffer"]
    D --> X["exit: confirmar status, accion de ciclo de vida"]
    I --> R["Actualizar solo x0; ERET al PC siguiente"]
    W --> R
    X --> K["PC EL1 constante, restaurar boot"]
    R --> A
    K --> L["TLBI, retirar ventana, recuperar PMM"]
```

La ruta no es una IRQ; está enmascarada mientras se procesa SVC en EL1. No suma 4 a ELR: ya es la instrucción posterior. Un retorno normal cambia solo x0. Exit se representa como acción separada en Zig y no retorna a EL0.

## ABI experimental v1

| ID x8 | Operación | Argumentos | Resultado |
|---:|---|---|---|
| 0 | info | x0 selector | 0: versión 1; 1: ticks del reloj; 2: límite write 256 (selector, no retorno constante) |
| 1 | write | x0 fd=1, x1 VA usuario, x2 longitud | Bytes aceptados por UART, incluso menos que longitud |
| 2 | exit | x0 status 0..255 | No retorna al programa; boot recibe status mediante dueño del contexto |

Los argumentos x3..x5 están disponibles y no se usan todavía. Los IDs de 64 bits no se truncan; desconocido devuelve ENOSYS. Los inmediatos SVC distintos de cero en el contexto público también devuelven ENOSYS, incluso el privado del hito 07.

| Error en x0 (i64) | Valor | Condición |
|---|---:|---|
| EBADF | -9 | FD distinto de 1 |
| EAGAIN | -11 | UART no aceptó ningún byte tras sondeo acotado |
| EFAULT | -14 | Buffer no autorizado/traducción no verificable |
| EINVAL | -22 | Selector info desconocido o exit >255 |
| ENOSYS | -38 | ID o inmediato desconocido |
| EOVERFLOW | -75 | Contador ticks no cabe en i64 positivo |
| EMSGSIZE | -90 | write >256 bytes |

Los valores se codifican completos, en complemento a dos en x0. Ejemplo assembly del programa original:

~~~asm
mov x0, #1       // stdout
adr x1, mensaje // VA de usuario (no PA)
mov x2, #18      // bytes
mov x8, #1       // write
svc #0
~~~

El código ya está incluido en la página dedicada RO/X de prueba. No se incluye una biblioteca estándar ni se reserva el resto de llamadas propuestas de forma definitiva.

## Copia de usuario

```text
VA, longitud
    │  FD=1, len<=256; len=0 → 0 sin tocar puntero
    ▼
Plan completo de hojas (1 o 2)
    │ overflow, rango VA, hojas del contexto, huecos
    ▼
Comprobar todas las hojas reales
    │ descriptor AP, UXN/PXN, PA, AT S1E0R
    │ alias identidad EL1 y propiedad PMM
    ▼
Copiar a [256]u8 local usando PA verificada
    ▼
UART writeBounded (hasta 4096 sondeos TXFF por byte)
    └── resultado 0..len / EAGAIN si no hay progreso
```

El usuario puede leer el código RO, datos y pila; no acceder al kernel, MMIO, huecos, direcciones fuera de la ventana ni por alias físico. Si cruzar una página llega a un hueco, se rechaza toda la operación. No hay DMA, heap ni reserva en syscall; las páginas ya existen. El sondeo limita la cantidad de iteraciones, no el tiempo de pared. No garantiza que toda longitud se acepte; no reintentar dentro del kernel. Se emiten bytes crudos, sin añadir CR a LF. Los logs de kernel existentes sí normalizan LF a CRLF.

El plan puro admite hasta dos hojas contiguas en VA aunque sus PA sean dispersas; la ventana real del hito 07 tiene huecos. Cada hoja se compara con el descriptor y traducción reales. La copia se hace bajo IRQ enmascaradas, un CPU y una ventana inmutable; futura concurrencia obliga a fijar páginas/serializar vida útil. No es un copy_to_user genérico ni se permite escribir punteros de usuario.

## Prueba de invitado

El primer programa original de hito 07 sigue verificando siete abortos, IRQ EL0 y SVC privado, regreso a EL1. Sin volver a reservar marcos, se entra por segunda vez en EL0, en una entrada distinta de la misma página. El programa original hace 29 SVC y comprueba su resultado después de cada llamada que retorna:

- 3 info correctos (versión, ticks, límite), selector inválido, ID desconocido y uno con bits altos, inmediato distinto de cero y SVC privado rechazado en fase pública.
- 3 write válidos desde código RO, datos y pila; bytes exactos `USER stdout: code\n`, `USER stdout: data\n`, `USER stdout: stack\n` (55 bytes). Cero longitud/NULL permitido sin lectura.
- FD incorrecto y FD con bits altos; longitud excesiva y 2^64−1. NULL no vacío, hueco, cruce código→hueco y datos→hueco, fin de pila, punteros kernel/MMIO/alias identidad, overflow de dirección y VA fuera de 39 bits: errores esperados, sin salida.
- Estado de salida 256 rechazado; esperar IRQ lower EL real y consultar ticks de nuevo, que deben aumentar. Exit(42) no retorna a usuario, selecciona continuación EL1 constante.
- GPR (x1..x5/x8/x9/x26 y SP), NZCV, FPCR/FPSR, q0/q31 en bytes extremos tras SVC. PC correcto demostrado por el orden de las instrucciones y por el retorno de todas las llamadas; no es una prueba exhaustiva de cada patrón de cada registro.
- Contabilidad: 8 éxitos de retorno, 20 errores, una salida; recuperar la rama del primer programa y del segundo, sin otras reservas; conservar kernel y código, memoria anterior restaurada. IRQ posterior de EL1 confirma reloj; siguen seis cambios del scheduler y pruebas de hitos previos.

Pruebas nativas del dispatcher con backend falso (info/IDs/exit, validación previa a copy, copia fallida sin escritura, UART parcial/EAGAIN) y range plan (bordes, huecos, VA/overflow, PA dispersas), validador Python de resultados/stdout exactos y QEMU 32/64 MiB ReleaseSmall/Debug. No exponer syscalls a código externo aún. Verificado en [CI #36](https://github.com/Dekeitt/nano-os/actions/runs/52093087795): 28 Python, 29 Zig, 25/25 pasos en ambos modos y seis arranques QEMU.

[ADR-008](adr/0008-abi-svc.md)

## Resultados reproducibles

[CI #36](https://github.com/Dekeitt/nano-os/actions/runs/52093087795) – commit `ff63dfe`, 27 de diciembre de 2026.

| Compilación | ELF (B) | PT_LOAD (B) | Marcos libres 32 MiB | Marcos libres 64 MiB |
|---|---:|---:|---:|---:|
| ReleaseSmall normal | 25.120 | 40.692 | 7919 | No medido |
| ReleaseSmall probe | 54.024 | 67.028 | 7909 | 16101 |
| Debug normal | 1.241.992 | 193.500 | 7881 | No medido |
| Debug probe | 1.368.352 | 263.156 | 7862 | 16054 |

PT_LOAD es suma de memoria de segmentos, incluye pila/BSS, no toda RAM consumida. ReleaseSmall normal conserva exactamente los tamaños del hito 07. El probe crece 4.120 B de archivo y 3.124 B de PT_LOAD; cuesta un marco residente adicional frente al probe anterior (Debug dos). Durante ambas entradas EL0 se usan los mismos cuatro marcos dinámicos: 7905/16097 en ReleaseSmall y 7858/16050 en Debug. Todos se recuperan, las tres traducciones desaparecen tras TLBI. No hay otra reserva para syscalls. El normal carece de programa EL0 y no enlaza toda la ruta de pruebas; no extrapolar su tamaño al kernel con procesos.

Salida real ReleaseSmall 32 MiB (extracto de CI):

~~~text
SYSCALL: begin abi=1 max_write=256
USER stdout: code
USER stdout: data
USER stdout: stack
SYSCALL: result calls=29 ok=8 errors=20 bytes=55 exit=42 irq=1 free=7905
USER: return el=1 faults=7 irq=1 data=28225 restored=7909 unmapped=3
NANO_USER_OK
NANO_SYSCALL_OK
TIMER: IRQ count=9
~~~

El oráculo verifica el orden de marcadores y los bytes exactos de stdout. Los cuatro probes producen los mismos resultados de SVC e IRQ; nueve IRQ totales (6 preempción EL1, 1 EL0 privado, 1 EL0 público, 1 después). Se conservan las pruebas anteriores y la ruta normal no emite ningún marcador de syscall.

No se ha medido latencia de SVC/UART, uso máximo de pila ni hardware físico. Aunque el sondeo es acotado y las páginas están autorizadas y serializadas, no es una ABI estable ni un mecanismo de aislamiento general multiproceso.


**Continuación:** [Hito 09 — ELF64 y proceso activo](09-procesos.md) reutiliza esta ABI y valida las páginas del nuevo dueño, incluidas constantes RO.


[Hito 10](10-vfs.md) amplía el despacho v1 únicamente para el dueño ELF con open/close/read y write a FD de archivo; conserva el despacho antiguo del probe estático.
