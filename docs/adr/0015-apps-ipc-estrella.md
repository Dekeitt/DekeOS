# ADR 0015 — Sesión gráfica de cuatro procesos con IPC estrella

**Estado:** experimental, verificado en [CI #69](https://github.com/Dekeitt/nano-os/actions/runs/52136776310).

- Perfil separado `nano-apps.elf`: un compositor y tres ELF originales
  cada uno con rama privada, reutilizar cargador, reaper, GPU, input y VFS.
- Router fijo de tres Mailboxes del hito 12 (sin grants). Identidad
  derivada del slot, SVC 8 envío y SVC 13 recepción bloqueante por peer.
  No peers laterales. El scheduler solo activa una rama y comprueba
  traducciones/aislamiento de alias de las otras.
- Mensajes de vista 64 bytes y tecla 2 bytes; política y renderizado
  de texto en compositor EL0. Mosaico fijo para demostrar procesos y
  minimizar coste; conservar perfil H14 de ventanas arrastrables.
- Editor puede guardar en RAM; explorador RO con list ordinal; calculadora
  sin VFS. Los tres no tienen permisos de dibujo/input. Cierre/fallo
  de cliente no elimina otros; cierre del servidor despierta clientes,
  límite de cooperación tras cierre.
- Sin páginas compartidas ni framebuffer adicional. Reutilizar colas
  existentes; entrada aún por tick y WFI. Se difiere IRQ de dispositivos,
  integración de apps de libre creación, Unicode, edición avanzada y
  persistencia. No ABI estable ni seguridad de producción.
