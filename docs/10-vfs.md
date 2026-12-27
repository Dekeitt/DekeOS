# Hito 10 — Sistema virtual de archivos en RAM

## Arquitectura

```mermaid
flowchart TD
    A["Aplicación EL0 / hello.elf"] --> B["SVC: open, close, read, write"]
    B --> C["ABI; validar FD, longitud y rango"]
    C --> D["Tabla de descriptores del proceso"]
    D --> E["VFS raíz plana"]
    E --> F["4 nodos RAM de 512 B"]
    C --> G["stdout FD 1 / PL011"]
    H["Exit / aborto"] --> I["Reaper: cerrar todos los FD"]
    I --> D
```

El VFS separa el nombre y datos del archivo de su apertura. El nodo dura hasta el reinicio; la apertura dura como máximo lo que dura el proceso. Dos aperturas del mismo fichero tienen posiciones independientes. El almacén usa cuatro buffers de tamaño fijo, no páginas PMM nuevas. El fichero de bienvenida `/welcome.txt` es de solo lectura. Los restantes tres nodos pueden crearse con nombres ASCII válidos (letras, números, punto, guion y guion bajo, no `.` ni `..`). Solo rutas absolutas de una componente: `/name`. La raíz es implícita, no se abre como fichero.

## ABI v1 ampliada (experimental)

| x8 | Operación | x0, x1, x2 | Resultado |
|---:|---|---|---|
| 0 | info | selector | Igual al hito 08 |
| 1 | write | fd, puntero, longitud | Bytes escritos o error |
| 2 | exit | status | Termina proceso |
| 3 | open | puntero ruta, longitud, flags | FD 3..6 o error |
| 4 | close | fd | 0 o error |
| 5 | read | fd, puntero, longitud | Bytes leídos, 0 EOF, o error |

Flags: lectura 1, escritura 2, crear 4, truncar 8; combinar por OR, crear/truncar requieren escritura. No se lee terminador NUL: copia exacta de bytes (máx. 32), ruta vacía inválida. I/O máx. 256 B por syscall; FD 1 conserva UART y su EAGAIN/progreso parcial. Fichero RAM no acepta escritura parcial si excede 512 B. Sin seek, append, unlink, directorios anidados ni permisos multiusuario. Cerrar no elimina contenido. El descriptor parte de posición cero, y un truncado por otro handle conserva las posiciones independientes; no se permiten huecos. Los FD se comprueban completos (u64). El probe de ABI estática no tiene VFS.

| Error | Valor | Caso |
|---|---:|---|
| ENOENT | -2 | No existe y no crear |
| EIO | -5 | Invariante interna no válida |
| EBADF | -9 | Descriptor/acceso de la apertura inválido |
| EACCES | -13 | Archivo de solo lectura |
| EFAULT | -14 | Rango usuario no permitido |
| EISDIR | -21 | Ruta raíz |
| EINVAL | -22 | Flags, ruta o posición inválida |
| EMFILE | -24 | Tabla llena |
| ENOSPC | -28 | Almacén o fichero lleno |
| ENAMETOOLONG | -36 | Ruta superior a 32 B |
| EMSGSIZE | -90 | Transferencia superior a 256 B |

## Copia transaccional

```text
read(fd, destino, len)
  ├─ peek: obtener los bytes sin mover offset
  ├─ EOF/cero → devolver 0 sin acceder a destino
  ├─ plan de todas las páginas de la longitud solicitada
  ├─ verificar RW y AT S1E0W, PA y propietario
  ├─ copiar solo los bytes disponibles por alias EL1
  └─ confirmar offset después de la copia
```

En write/open se copia primero todo el buffer de entrada a memoria privada del kernel. Un error de puntero, tabla llena o falta de capacidad no cambia el archivo ni posición, ni produce salida parcial de archivo. Las páginas RX/RO se pueden leer pero nunca escribir por read. IRQ enmascaradas y único contexto activo evitan TOCTOU durante la copia. No se desreferencian punteros EL0 directamente.

## Pruebas

- Nativas: nombres, flags, accesos, tabla llena, rollback de creación/truncado, capacidad, EOF, cursor independiente; despacho real con backend simulado para crear/escribir/leer y EFAULT sin efectos; plan de copia RW entre dos páginas y rechazo de segunda RX/RO/hueco.
- Invitado: ELF Zig original lee bienvenida, prueba punteros RO/RX/kernel/MMIO/guardia/overflow, transferencia cruzando dos páginas RW, EOF y cola sin modificar. Crea y reabre nota; comprueba que write y read inválidos no alteran cursor, prueba truncado, agota FD y cuatro slots, llena 512 B y rechaza crecimiento sin prefijo.
- Se realizan dos ejecuciones normales y cuatro abortos de proceso. Cada salida normal deja 2 FD abiertos y cada aborto deja 1; EL1 cierra todos. La segunda ejecución ve archivos de la primera pero no sus FD. Al final se validan cuatro archivos, 0 descriptores y mismas páginas PMM libres. Se conservan las pruebas de memoria, scheduler, SVC y loader anteriores.

Verificado en [CI #45](https://github.com/Dekeitt/nano-os/actions/runs/52127796555): 32 Python, 42 Zig, 29/29 pasos en ambos modos y seis arranques QEMU.

[ADR-010](adr/0010-vfs-ram.md)

## Resultados reproducibles

[CI #45](https://github.com/Dekeitt/nano-os/actions/runs/52127796555), commit `9c004d0`, 27 de diciembre de 2026.

| Compilación | ELF (B) | PT_LOAD (B) | Libres 32 MiB | Libres 64 MiB |
|---|---:|---:|---:|---:|
| ReleaseSmall normal | 25.120 | 40.860 | 7919 | No medido |
| ReleaseSmall probe | 82.712 | 102.276 | 7901 | 16093 |
| Debug normal | 1.242.632 | 193.868 | 7881 | No medido |
| Debug probe | 1.490.808 | 334.996 | 7843 | 16035 |

Store=2192 B (2048 datos + 144 metadatos/acolchado), Table=24 B por dueño, medidos en AArch64. Normal sin crecimiento. Probe aumenta 4096 B de archivo y 7108 B PT_LOAD, dos marcos residentes más ReleaseSmall (seis Debug) frente a 09; incluye código y aplicación de prueba ampliados. Durante cada proceso 8 marcos dinámicos (32 KiB), quedan 7893/16085 ReleaseSmall, 7835/16027 Debug; se recuperan todos. No hay asignaciones PMM del disco ni la tabla.

Extracto real ReleaseSmall 32 MiB:

~~~text
VFS: ready files=1 slots=4 fds=4 capacity=512 store=2192 table=24
PROC: rollback attempts=8 invalid=2 restored=7901
VFS user: OK
PROC: exit mode=0 status=23 irq=1 restored=7901 unmapped=6
VFS: reaped mode=0 closed=2 remaining=0
VFS: reaped mode=1 closed=1 remaining=0
VFS: reaped mode=2 closed=1 remaining=0
VFS: reaped mode=3 closed=1 remaining=0
VFS: reaped mode=4 closed=1 remaining=0
VFS user: OK
PROC: exit mode=0 status=23 irq=1 restored=7901 unmapped=6
VFS: reaped mode=0 closed=2 remaining=0
VFS: final files=4 handles=0 restored=7901
NANO_VFS_OK
TIMER: IRQ count=11
~~~

Cuatro probes verdes; se cierran 8 descriptores por probe, archivos perduran solo en RAM. La imagen normal aún no ejecuta aplicaciones ni incluye VFS. Sin hardware físico, medición de latencia, ejecución desde VFS ni persistencia.
