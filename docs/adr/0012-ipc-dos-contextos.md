# ADR-012 — Dos contextos, IPC acotado y grant compartido fijo

## Estado
Experimental; verificado en [CI #54](https://github.com/Dekeitt/nano-os/actions/runs/52130668242).

## Decisión
- Mantener TTBR0 y raíz EL1 comunes: dos ramas L1[3] privadas y selladas coexisten en memoria pero solo una está publicada. BBM con TLBI global en cada activación/retirada. No ASID ni SMP.
- IRQ y SVC de espera/exit/fault guardan Frame completo y SP_EL0 en un slot estático; retorno fijo a coordinador EL1, que publica la rama elegida y reentra mediante un único restaurador. Ninguna asignación ni retirada durante IRQ. Round robin de dos ranuras.
- IPC de mensajes por capacidad fija de sesión, FIFO 2×2 mensajes de 64 B máx.; identidad no falsificable con un argumento de usuario. Send no bloqueante y receive opcionalmente bloqueante. Si los dos esperan sin mensajes, devolver EDEADLK al último. Cierre despierta al peer, mensajes ya enviados pueden drenarse, inbox propio descartado y limpiado.
- Un grant fijo de una página, A RW/NX, B RO/NX, fuera de las ventanas de copia SVC. Un dueño físico de sesión; revocación de ambas hojas y zero/free al primer exit/fault. Private frames no se comparten.
- Perfil de autoprueba IPC separado, conservar kernel mínimo y shell. Mantener ABI experimental v1 con 8 send, 9 receive solo para contexto IPC. No integrar UART IRQ ni gestión de procesos arbitrarios hasta disponer de infraestructura general y pruebas.
