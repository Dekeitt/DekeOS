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

Pruebas nativas del dispatcher con backend falso (info/IDs/exit, validación previa a copy, copia fallida sin escritura, UART parcial/EAGAIN) y range plan (bordes, huecos, VA/overflow, PA dispersas), validador Python de resultados/stdout exactos y QEMU 32/64 MiB ReleaseSmall/Debug. No exponer syscalls a código externo aún. Resultados de CI pendientes.

[ADR-008](adr/0008-abi-svc.md)
