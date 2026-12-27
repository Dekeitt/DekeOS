# ADR-009 — Un proceso activo y cargador ELF64 estático

## Estado
Aceptada experimentalmente. No es ABI congelada ni aislamiento entre procesos concurrentes.

## Contexto
El hito 08 ejecuta dos programas de autoprueba en una página RO del kernel. Queremos una aplicación independiente, no ampliar todavía el scheduler ni introducir VFS.

## Decisión
- ELF64 little-endian ET_EXEC EM_AARCH64, segmentos PT_LOAD R-X/R--/RW-, alineación de 4 KiB, máximo 8 cabeceras, 16 hojas de imagen y archivo 128 KiB. No intérprete, relocación dinámica ni segmentos solapados; punto de entrada en bytes de archivo RX. Ignorar p_paddr, elegir PA con PMM.
- Reutilizar slot exclusivo L1[3] desconectado, un L2 y un L3; 16 hojas más pila RW/NX en 0xc01fe000, huecos/guardias a ambos lados.
- Reservar y poner a cero marcos únicos, copiar p_filesz por páginas, BSS cero; limpiar D-cache a PoU e invalidar I-cache antes de ejecutar. Sellar alias de identidad de RX/R como RO/NX con break-before-make + TLBI antes de publicar. Mantener todos los alias EL0 físicos inaccesibles. El sellado requiere hojas identidad de 4 KiB existentes: no dividir bloques de 2 MiB todavía; si una hoja no existe se rechaza toda la carga y se recuperan marcos. No se reserva una arena permanente.
- Serializar bajo IRQ enmascaradas; un solo proceso activo, metadatos de dueño estático construidos in situ, sin cambio de TTBR0/ASID. ERET con SP_EL0 privado, argumentos de prueba y registros limpios. IRQ del reloj retorna al mismo frame. SVC usa páginas del dueño; .ro también puede leerse. Exit o excepción síncrona no SVC cambia exclusivamente a una continuación EL1 constante, nunca reanuda fallo. Reaper en EL1 retira raíz, TLBI, restaura alias, limpia y devuelve marcos.
- Aplicación Zig original hello.elf enlazada por separado, embebida como bytes en el probe; normal no arranca aplicaciones todavía. Sin ejecución arbitraria desde disco, kernel de producción, SMP o procesos simultáneos. Pruebas de rollback por presupuesto inyectado por cada reserva, abortos reales y segunda ejecución.

## Consecuencias
El subconjunto del formato es intencionalmente restrictivo. La pila es de una página, no hay argv/envp/libc ni relocaciones. Un proceso que no termina puede monopolizar EL0; no hay cancelación por cuota ni scheduling de procesos. Próxima fase: RAM disk/VFS básico; gestionar espacios múltiples y dividir bloques identidad cuando se justifique el coste.
