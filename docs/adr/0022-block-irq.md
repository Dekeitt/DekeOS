# ADR 0022 — IRQ y plazo físico para espera de VirtIO Block

Estado: aceptado tras [CI #120](https://github.com/Dekeitt/nano-os/actions/runs/52252138072).

- El escritorio persistente tiene una única petición DMA en vuelo y
  ningún EL0 ejecutándose durante la espera síncrona. Mantener ese
  contrato; sin hilos, nuevas páginas, ABI ni colas adicionales.
- Seleccionar SPI por ruta DTB. ACK MMIO y EOI GIC; la ISR no toca DMA.
  Validar siempre used.idx, entrada, estado y configuración.
- Verificación con DAIF.I=1 hasta WFI, atención IRQ y nuevo chequeo.
  Comparador de tiempo físico absoluto de 3 s solo si hay espera;
  el IRQ de plazo no es un quantum. Restaurar periodicidad al salir
  sin perturbar el reloj monotónico.
- Error post-publicación: fail-stop, no copiar ni reutilizar DMA
  antes de reset confirmado. Preservar FLUSH y permisos del perfil.
- `-Dblock-irq=false` conserva el sondeo de referencia; marcas A/B y
  probe de timeout solo bajo opción de compilación. Prueba en disco
  desechable; conservar regresiones históricas.
- Método y límites: [H21](../21-block-irq.md).

Resultado: 214.207.452→138 consultas bajo límite de 20 IOPS, CPU QEMU
2610→1540 ms; 104 páginas dinámicas y mínimo intactos. Se acepta
una página estática más en perfil normal Small/Debug; sin límite
la mediana de petición aumenta, mantener alternativa por sondeo.
