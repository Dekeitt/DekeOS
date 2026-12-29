"""Prueba del invitado: arranque, PMM, MMU, heap, scheduler, EL0, syscalls, excepciones e IRQ."""
import re
import subprocess
import sys

WINDOW = 0xfffffffffe000000  # ventana EL0, traducida por TTBR1


def validate_boot_memory(output: bytes, memory_mib: int, probes: bool,
                         mmio_count: int = 3, expected_reclaim=None) -> dict:
    """Oráculo exacto del perfil QEMU directo (sin reservas reales ni initrd)."""
    if b"BOOT ERROR" in output or b"FATAL EXCEPTION" in output:
        raise ValueError("el kernel notificó un error")
    dtb = re.search(rb"DTB: size=([0-9]+) ram_regions=([0-9]+) reserved_regions=([0-9]+)\r?\n", output)
    if not dtb or not 40 <= int(dtb[1]) <= 0x100000 or int(dtb[2]) != 1 or int(dtb[3]) != 0:
        raise ValueError("DTB inválido o mapa no esperado de QEMU directo")
    bootmem = re.search(rb"BOOTMEM: reclaim=([01]) pages=([0-9]+)\r?\n", output)
    if not bootmem:
        raise ValueError("falta decisión de memoria de arranque")
    reclaim, recovered = map(int, bootmem.groups())
    if recovered != reclaim * 255 or (expected_reclaim is not None and reclaim != expected_reclaim):
        raise ValueError("páginas DTB reclamadas incorrectas")
    if probes and (b"BOOTMEM: mappings verified" not in output or
                   (b"BOOTMEM: poison verified" in output) != bool(reclaim)):
        raise ValueError("faltan la prueba con RAM sucia o los permisos")
    pmm = re.search(rb"PMM: total=([0-9]+) reserved=([0-9]+) free=([0-9]+) bitmap=([0-9]+) capacity=([0-9]+)\r?\n", output)
    if not pmm:
        raise ValueError("faltan contadores del PMM")
    total, reserved, free, bitmap, capacity = (int(value) for value in pmm.groups())
    if total != memory_mib * 256 or reserved + free != total or reserved < 256 - recovered or free < 2:
        raise ValueError("contadores de memoria inconsistentes")
    if bitmap != ((total + 63) // 64) * 16 or capacity != 4096:
        raise ValueError("tamaño de bitmap inesperado")
    if probes:
        probe = re.search(rb"PMM: probe_pages=([0-9]+) restored=([0-9]+)\r?\n", output)
        if not probe or int(probe[1]) != free or int(probe[2]) != free:
            raise ValueError("el PMM no agotó y recuperó todas las páginas libres")

    layout = re.search(rb"MMU: layout text=(0x[0-9a-f]{16}) rodata=(0x[0-9a-f]{16}) data=(0x[0-9a-f]{16}) end=(0x[0-9a-f]{16})\r?\n", output)
    if not layout:
        raise ValueError("faltan fronteras de las secciones")
    text_start, ro_start, data_start, kernel_end = (int(value, 16) for value in layout.groups())
    if not text_start == 0x40100000 < ro_start < data_start < kernel_end <= 0x42000000 or any(v % 4096 for v in (text_start, ro_start, data_start, kernel_end)):
        raise ValueError("secciones del kernel fuera de orden o sin alinear")
    if reserved != (kernel_end - 0x40000000) // 4096 - recovered:
        raise ValueError("reserva de arranque no cubre exactamente el prefijo QEMU")
    ram_end = 0x40000000 + memory_mib * 1024 * 1024

    def frame(addr, count=1):
        # Todo el tramo en el prefijo reciclado O después del kernel; no
        # aceptar una guarda, dirección de código/datos o cruce de límites.
        end = addr + count * 4096
        return addr % 4096 == 0 and (
            (reclaim and 0x40001000 <= addr < end <= text_start) or
            kernel_end <= addr < end <= ram_end)

    mmu = re.search(rb"MMU: root=(0x[0-9a-f]{16}) tables=([0-9]+) pages=([0-9]+) blocks=([0-9]+) scratch=([0-9]+) free=([0-9]+)\r?\n", output)
    if not mmu:
        raise ValueError("faltan contadores de las tablas")
    root = int(mmu[1], 16)
    tables, pages, blocks, scratch, remaining = map(int, mmu.groups()[1:])
    if not frame(root):
        raise ValueError("raíz de tablas fuera de RAM o mal alineada")
    if not 1 <= tables <= 96 or scratch != int(probes) or remaining != free - tables - scratch:
        raise ValueError("contabilidad de tablas o scratch incorrecta")
    if blocks != memory_mib // 2 - 1 or pages + blocks * 512 != total - 256 + recovered + mmio_count + scratch:
        raise ValueError("cobertura/granularidad de mapeo incorrecta para QEMU")
    return dict(total=total, reserved=reserved, free=free, recovered=recovered,
                reclaim=reclaim, kernel_pages=(kernel_end-text_start)//4096,
                text_start=text_start, ro_start=ro_start, data_start=data_start,
                kernel_end=kernel_end, root=root, tables=tables, pages=pages,
                blocks=blocks, scratch=scratch, remaining=remaining, frame=frame)


def validate(output: bytes, memory_mib: int = 32, probes: bool = True) -> int:
    if b"BOOT ERROR" in output or b"FATAL EXCEPTION" in output or b"IRQ inesperada" in output:
        raise ValueError("el kernel notificó un error")

    markers = [
        b"NanoOS 0.1 | AArch64 / Zig",
        b"CPU: EL1; BSS: OK",
        b"NANO_BOOT_OK",
        b"VECTORS: VBAR=",
    ]
    if probes:
        markers += [b"EXC: BRK ", b"NANO_EXCEPTION_OK", b"MEM: probe cases=10032", b"NANO_MEM_OK"]
    markers += [b"DTB: size=", b"BOOTMEM: reclaim=", b"PMM: total=", b"NANO_PMM_READY"]
    if probes:
        markers += [b"PMM: probe_pages=", b"NANO_PMM_OK"]
    markers += [b"MMU: layout text=", b"MMU: root=", b"MMU: SCTLR=", b"NANO_MMU_READY"]
    if probes:
        markers += [b"BOOTMEM: mappings verified", b"MMU: alias=", b"EXC: DATA_ABORT ", b"EXC: DATA_ABORT ",
                    b"MMU: rodata=", b"NANO_MMU_OK"]
    markers += [b"HEAP: header=", b"NANO_HEAP_READY"]
    if probes:
        markers += [b"HEAP: packed=", b"NANO_HEAP_OK"]
    markers += [b"SCHED: slots=", b"NANO_SCHED_READY"]
    if probes:
        markers += [b"SCHED: stack_a="]
    markers += [b"GICv2: timer INTID=30", b"TIMER: frequency="]
    if probes:
        markers += [b"SCHED: switches=", b"NANO_SCHED_OK", b"USER: map ", b"USER: targets ",
                    b"NANO_USER_READY"]
        markers += [f"USER: fault step={step} ".encode() for step in range(1, 8)]
        markers += [b"USER: SVC ", b"SYSCALL: begin ", b"USER stdout: code", b"USER stdout: data",
                    b"USER stdout: stack", b"SYSCALL: result ", b"USER: return ", b"NANO_USER_OK",
                    b"NANO_SYSCALL_OK", b"VFS: ready ", b"PROC: rollback ", b"PROC: run mode=0 ", b"ELF stdout: hello",
                    b"ELF cross: OK", b"VFS user: OK", b"PROC: exit mode=0 ", b"PROC: run mode=1 ", b"PROC: fault mode=1 ",
                    b"PROC: run mode=2 ", b"PROC: fault mode=2 ", b"PROC: run mode=3 ", b"PROC: fault mode=3 ",
                    b"PROC: run mode=4 ", b"PROC: fault mode=4 ", b"PROC: run mode=0 ", b"ELF stdout: hello",
                    b"ELF cross: OK", b"VFS user: OK", b"PROC: exit mode=0 ", b"NANO_PROCESS_OK", b"VFS: final ", b"NANO_VFS_OK", b"TIMER: IRQ count=", b"NANO_TIMER_OK"]
    else:
        markers += [b"NANO_IDLE_READY"]
        if any(m in output for m in (b"EXC: BRK ", b"MEM: probe", b"NANO_MEM_OK", b"EXC: DATA_ABORT ", b"PMM: probe_pages=",
                                    b"BOOTMEM: poison verified", b"BOOTMEM: mappings verified", b"MMU: alias=", b"HEAP: packed=", b"NANO_HEAP_OK", b"SCHED: stack_a=", b"SCHED: switches=",
                                    b"NANO_SCHED_OK", b"USER: ", b"USER stdout:", b"SYSCALL: ", b"NANO_USER_READY", b"NANO_USER_OK",
                                    b"NANO_SYSCALL_OK", b"PROC: ", b"ELF stdout:", b"ELF cross:", b"NANO_PROCESS_OK", b"VFS:", b"VFS user:", b"NANO_VFS_OK", b"NANO_TIMER_OK")):
            raise ValueError("autopruebas presentes en el arranque normal")
    position = 0
    for marker in markers:
        position = output.find(marker, position)
        if position < 0:
            raise ValueError(f"falta marcador o está fuera de orden: {marker!r}")
        position += len(marker)

    vector = re.search(rb"VECTORS: VBAR=(0x[0-9a-f]{16})\r?\n", output)
    if not vector:
        raise ValueError("no hay una VBAR de 64 bits")
    vbar = int(vector[1], 16)
    if not 0x40100000 <= vbar < 0x42000000 or vbar % 2048:
        raise ValueError("VBAR fuera del kernel o mal alineada")

    if probes:
        brk = re.search(
            rb"EXC: BRK slot=4 ESR=(0x[0-9a-f]{16}) ELR=(0x[0-9a-f]{16}) "
            rb"FAR=0x[0-9a-f]{16} SPSR=(0x[0-9a-f]{16})\r?\n", output
        )
        if not brk:
            raise ValueError("faltan registros del BRK desde EL1h")
        esr, elr, spsr = (int(value, 16) for value in brk.groups())
        if ((esr >> 26) & 0x3f) != 0x3c or (esr & 0xffff) != 0x4e41:
            raise ValueError("síndrome de BRK inesperado")
        if not 0x40100000 <= elr < 0x42000000 or elr % 4:
            raise ValueError("ELR fuera del kernel o mal alineado")
        if spsr & 0xf != 5:  # M[3:0] = 0101, AArch64 EL1h.
            raise ValueError("el BRK no procede de EL1h")

    memory = validate_boot_memory(output, memory_mib, probes)
    text_start, ro_start, data_start, kernel_end, root, remaining, frame = (
        memory[key] for key in ("text_start", "ro_start", "data_start", "kernel_end", "root", "remaining", "frame"))
    registers = re.search(rb"MMU: SCTLR=(0x[0-9a-f]{16}) TCR=(0x[0-9a-f]{16}) MAIR=(0x[0-9a-f]{16}) TTBR0=(0x[0-9a-f]{16})\r?\n", output)
    if not registers:
        raise ValueError("faltan registros MMU")
    sctlr, tcr, mair, ttbr0 = (int(value, 16) for value in registers.groups())
    expected_tcr = 32 | (1 << 8) | (1 << 10) | (3 << 12) | (39 << 16) | (1 << 22) | (1 << 24) | (1 << 26) | (3 << 28) | (2 << 30)
    if sctlr & 0x81005 != 0x81005 or tcr != expected_tcr or mair != 0xff00 or ttbr0 != root:
        raise ValueError("MMU, cachés, WXN o atributos incorrectos")
    if probes:
        alias = re.search(rb"MMU: alias=(0x[0-9a-f]{16}) physical=(0x[0-9a-f]{16}) PAR=(0x[0-9a-f]{16})\r?\n", output)
        rodata = re.search(rb"MMU: rodata=(0x[0-9a-f]{16}) unchanged\r?\n", output)
        if not alias or not rodata:
            raise ValueError("faltan prueba de alias o rodata")
        va, pa, par = (int(v, 16) for v in alias.groups())
        ro = int(rodata[1], 16)
        if va != 0x80000000 or va == pa or pa % 4096 or par & 1 or par & 0x0000fffffffff000 != pa:
            raise ValueError("traducción no identidad incorrecta")
        if not frame(pa) or pa == root:
            raise ValueError("alias no corresponde a un marco de prueba")
        if not ro_start <= ro < data_start or ro % 8:
            raise ValueError("rodata fuera del kernel")
        faults = re.findall(rb"EXC: DATA_ABORT slot=4 ESR=(0x[0-9a-f]{16}) ELR=(0x[0-9a-f]{16}) FAR=(0x[0-9a-f]{16}) SPSR=(0x[0-9a-f]{16})\r?\n", output)
        if len(faults) != 2:
            raise ValueError("se requieren exactamente dos Data Abort de protección")
        for fault, target in zip(faults, (va, ro)):
            esr, elr, far, spsr = (int(v, 16) for v in fault)
            if (esr >> 26) & 0x3f != 0x25 or esr & 0x3f != 0x0f or not esr & 0x40 or not esr & (1 << 25) or esr & 0x480:
                raise ValueError("Data Abort no es por escritura a página RO L3")
            if far != target or not text_start <= elr < ro_start or elr % 4 or spsr & 0xf != 5:
                raise ValueError("FAR, ELR o SPSR de Data Abort incorrectos")
        if faults[0][1] != faults[1][1]:
            raise ValueError("los abortos no proceden de la misma instrucción de prueba")
    heap = re.search(rb"HEAP: header=([0-9]+) quantum=([0-9]+) max_request=([0-9]+) pages=([0-9]+) free=([0-9]+)\r?\n", output)
    if not heap or tuple(map(int, heap.groups())) != (80, 16, 4016, 0, remaining):
        raise ValueError("cabecera, límite o contabilidad inicial del heap incorrectos")
    if probes:
        heap_probe = re.search(rb"HEAP: packed=([0-9]+) peak_pages=([0-9]+) exhausted=([0-9]+) restored=([0-9]+) pages=([0-9]+) live=([0-9]+) bytes=([0-9]+)\r?\n", output)
        if not heap_probe or tuple(map(int, heap_probe.groups())) != (3, 3, remaining - 3, remaining, 0, 0, 0):
            raise ValueError("heap no empaquetó, agotó y recuperó exactamente la memoria")
    sched = re.search(rb"SCHED: slots=([0-9]+) stack_pages=([0-9]+) frame=([0-9]+)\r?\n", output)
    if not sched or tuple(map(int, sched.groups())) != (3, 2, 352):
        raise ValueError("configuración del scheduler incorrecta")
    if probes:
        stacks = re.search(rb"SCHED: stack_a=(0x[0-9a-f]{16}) stack_b=(0x[0-9a-f]{16}) allocated=([0-9]+) free=([0-9]+)\r?\n", output)
        if not stacks:
            raise ValueError("faltan pilas de trabajadores")
        a, b = (int(value, 16) for value in stacks.groups()[:2])
        if any(not frame(addr, 2) for addr in (a, b)) or abs(a - b) < 8192:
            raise ValueError("pilas fuera de RAM, solapadas o sin alinear")
        if any(base <= used < base + 8192 for base in (a, b) for used in (root, pa)):
            raise ValueError("pila solapa raíz MMU o alias de prueba")
        if tuple(map(int, stacks.groups()[2:])) != (4, remaining - 4):
            raise ValueError("contabilidad de pilas incorrecta")
        schedule = re.search(rb"SCHED: switches=([0-9]+) quanta_a=([0-9]+) quanta_b=([0-9]+) count_a=([0-9]+) count_b=([0-9]+) restored=([0-9]+)\r?\n", output)
        if not schedule:
            raise ValueError("faltan datos de preempción")
        switches, qa, qb, ca, cb, restored = map(int, schedule.groups())
        if switches < 6 or switches % 3 or qa != switches // 3 or qb != qa or ca < qa or cb < qb or restored != remaining:
            raise ValueError("round robin, progreso de trabajadores o recuperación de pilas incorrectos")
    if probes:
        user_map = re.search(rb"USER: map code=(0x[0-9a-f]{16}) code_pa=(0x[0-9a-f]{16}) data=(0x[0-9a-f]{16}) data_pa=(0x[0-9a-f]{16}) stack=(0x[0-9a-f]{16}) stack_pa=(0x[0-9a-f]{16}) frames=([0-9]+) free=([0-9]+)\r?\n", output)
        targets = re.search(rb"USER: targets kernel=(0x[0-9a-f]{16}) mmio=(0x[0-9a-f]{16}) guard=(0x[0-9a-f]{16})\r?\n", output)
        if not user_map or not targets:
            raise ValueError("faltan mapa EL0 o destinos de fallos")
        code, code_pa, data, data_pa, stack, stack_pa = (int(v, 16) for v in user_map.groups()[:6])
        kernel_target, mmio, guard = (int(v, 16) for v in targets.groups())
        if (code, data, stack, guard, mmio) != (WINDOW, WINDOW + 0x2000, WINDOW + 0x4000, WINDOW + 0x1000, 0x08000004):
            raise ValueError("ventana EL0 incorrecta")
        if code_pa % 4096 or not ro_start <= code_pa or code_pa + 4096 > data_start or not data_start <= kernel_target < kernel_end or kernel_target % 8:
            raise ValueError("código EL0 no pertenece a página RO dedicada o destino kernel inválido")
        if data_pa == stack_pa or any(not frame(addr) or addr in (root, pa) for addr in (data_pa, stack_pa)):
            raise ValueError("páginas privadas EL0 inválidas")
        if tuple(map(int, user_map.groups()[6:])) != (3, remaining - 3):
            raise ValueError("contabilidad de rama EL0 incorrecta")
        user_faults = re.findall(rb"USER: fault step=([0-9]+) slot=8 ESR=(0x[0-9a-f]{16}) ELR=(0x[0-9a-f]{16}) FAR=(0x[0-9a-f]{16}) SPSR=(0x[0-9a-f]{16})\r?\n", output)
        if len(user_faults) != 7:
            raise ValueError("se requieren siete abortos EL0")
        expected_far = (kernel_target, kernel_target, mmio, code, data, guard, data_pa)
        pcs = []
        for i, fault in enumerate(user_faults):
            if int(fault[0]) != i + 1:
                raise ValueError("secuencia de fallos EL0 incorrecta")
            esr, elr, far, spsr = (int(v, 16) for v in fault[1:])
            ec, status = (esr >> 26) & 0x3f, esr & 0x3f
            exact_status = (0x07,) if i == 5 else ((0x0e, 0x0f) if i == 6 else (0x0f,))
            if ec != (0x20 if i == 4 else 0x24) or status not in exact_status or not esr & (1 << 25) or esr & 0x480:
                raise ValueError("síndrome de aborto EL0 incorrecto")
            if i != 4 and bool(esr & 0x40) != (i in (1, 3)):
                raise ValueError("WnR de aborto EL0 incorrecto")
            if far != expected_far[i] or spsr & 0x3cf != 0x340 or elr % 4:
                raise ValueError("FAR/origen de aborto EL0 incorrecto")
            if (i == 4 and elr != data) or (i != 4 and not code <= elr < code + 4096):
                raise ValueError("PC de aborto EL0 fuera del programa")
            pcs.append(elr)
        if pcs[1:4] != [pcs[0]+4, pcs[0]+8, pcs[0]+12] or pcs[5] != pcs[3]+8 or pcs[6] != pcs[5]+4:
            raise ValueError("instrucciones de fallo no corresponden al programa EL0")
        svc = re.search(rb"USER: SVC slot=8 ESR=(0x[0-9a-f]{16}) ELR=(0x[0-9a-f]{16}) FAR=0x[0-9a-f]{16} SPSR=(0x[0-9a-f]{16})\r?\n", output)
        if not svc:
            raise ValueError("falta SVC privado de finalización")
        esr, elr, spsr = (int(v, 16) for v in svc.groups())
        if esr != 0x56004e42 or elr != pcs[6]+24 or spsr & 0x3cf != 0x340:
            raise ValueError("SVC privado inválido")
        syscall_begin = re.search(rb"SYSCALL: begin abi=([0-9]+) max_write=([0-9]+)\r?\n", output)
        syscall_result = re.search(rb"SYSCALL: result calls=([0-9]+) ok=([0-9]+) errors=([0-9]+) bytes=([0-9]+) exit=([0-9]+) irq=([0-9]+) free=([0-9]+)\r?\n", output)
        if not syscall_begin or tuple(map(int, syscall_begin.groups())) != (1, 256) or not syscall_result:
            raise ValueError("falta ABI o resultado de syscalls")
        calls, ok, errors, byte_count, exit_code, syscall_irq, syscall_free = map(int, syscall_result.groups())
        if (calls, ok, errors, byte_count, exit_code) != (29, 8, 20, 55, 42) or syscall_irq < 1 or syscall_free != remaining - 3:
            raise ValueError("resultado de syscalls, IRQ, memoria o exit incorrecto")
        begin_line = syscall_begin.end()
        result_line = syscall_result.start()
        if output[begin_line:result_line] != b"USER stdout: code\nUSER stdout: data\nUSER stdout: stack\n" and output[begin_line:result_line] != b"USER stdout: code\r\nUSER stdout: data\r\nUSER stdout: stack\r\n":
            raise ValueError("salida de write no coincide exactamente: copia parcial o salida en error")
        user_return = re.search(rb"USER: return el=1 faults=([0-9]+) irq=([0-9]+) data=([0-9]+) restored=([0-9]+) unmapped=([0-9]+)\r?\n", output)
        if not user_return:
            raise ValueError("falta retorno comprobado a EL1")
        faults_count, user_irq, data_value, restored, unmapped = map(int, user_return.groups())
        if faults_count != 7 or user_irq < 1 or data_value != 0x6e41 or restored != remaining or unmapped != 3:
            raise ValueError("ejecución EL0, IRQ, memoria o retirada incorrectas")
        process_irq = validate_process(output, remaining)
    clock = re.search(rb"TIMER: frequency=([1-9][0-9]*) Hz, rate=10 Hz\r?\n", output)
    if not clock:
        raise ValueError("frecuencia o tasa de temporizador inválida")
    if not probes:
        return 0
    count = re.search(rb"TIMER: IRQ count=([0-9]+)\r?\n", output)
    if not count or int(count[1]) <= switches + user_irq + syscall_irq + process_irq:
        raise ValueError("no se confirma una IRQ posterior a retirar los trabajadores y EL0")
    return int(count[1])


def validate_process(output: bytes, remaining: int) -> int:
    ready = re.search(rb"VFS: ready files=1 slots=4 fds=4 capacity=512 store=([0-9]+) table=([0-9]+)\r?\n", output)
    final = re.search(rb"VFS: final files=4 handles=0 restored=([0-9]+)\r?\n", output)
    if not ready or not final or not 2048 <= int(ready[1]) <= 4096 or not 1 <= int(ready[2]) <= 128 or int(final[1]) != remaining:
        raise ValueError("VFS: presupuesto, persistencia temporal o contabilidad inválidos")
    if len(re.findall(rb"VFS: reaped ", output)) != 6 or len(re.findall(rb"VFS user: OK", output)) != 2:
        raise ValueError("VFS: pruebas o recolecciones incompletas")
    rollback = re.search(rb"PROC: rollback attempts=([0-9]+) invalid=2 restored=([0-9]+)\r?\n", output)
    runs = list(re.finditer(rb"PROC: run mode=([0-9]+) entry=(0x[0-9a-f]{16}) pages=([0-9]+) frames=([0-9]+) free=([0-9]+)\r?\n", output))
    if not rollback or int(rollback[2]) != remaining or len(runs) != 6:
        raise ValueError("cargador ELF: rollback o ciclos incompletos")
    if len(re.findall(rb"PROC: exit ", output)) != 2 or len(re.findall(rb"PROC: fault ", output)) != 4:
        raise ValueError("cargador ELF: número de terminaciones incorrecto")
    expected = [0, 1, 2, 3, 4, 0]
    irq_total = 0
    first_entry = int(runs[0][2], 16)
    first_pages = int(runs[0][3])
    first_frames = int(runs[0][4])
    if not WINDOW <= first_entry < WINDOW + 0x2000 or first_entry % 4 or not 5 <= first_pages <= 17:
        raise ValueError("cargador ELF: entrada o páginas inválidas")
    if first_frames != first_pages + 1 or int(rollback[1]) != first_frames:
        raise ValueError("cargador ELF: tablas o reservas sin comprobar")
    end = output.find(b"NANO_PROCESS_OK", runs[-1].end())
    if end < 0:
        raise ValueError("falta marcador de procesos")
    for i, (run, mode) in enumerate(zip(runs, expected)):
        if (int(run[1]), int(run[2], 16), int(run[3]), int(run[4]), int(run[5])) != (
                mode, first_entry, first_pages, first_frames, remaining - first_frames):
            raise ValueError("cargador ELF: modo, entrada o contabilidad inválidos")
        body = output[run.end():runs[i+1].start() if i+1 < len(runs) else end]
        reap = re.search(rb"VFS: reaped mode=([0-9]+) closed=([0-9]+) remaining=0\r?\n$", body)
        if not reap or (int(reap[1]), int(reap[2])) != (mode, 2 if mode == 0 else 1):
            raise ValueError("VFS: descriptores no cerrados tras salida o aborto")
        body = body[:reap.start()]
        if mode == 0:
            finish = re.fullmatch(rb"ELF stdout: hello\r?\nELF cross: OK\r?\nVFS user: OK\r?\nPROC: exit mode=0 status=23 irq=([0-9]+) restored=([0-9]+) unmapped=([0-9]+)\r?\n", body)
            if not finish:
                raise ValueError("cargador ELF: stdout, BSS o exit incorrecto")
            irq, restored, unmapped = map(int, finish.groups())
            if irq < 1:
                raise ValueError("falta IRQ real del proceso")
        else:
            finish = re.fullmatch(rb"PROC: fault mode=([0-9]+) esr=(0x[0-9a-f]{16}) pc=(0x[0-9a-f]{16}) far=(0x[0-9a-f]{16}) irq=([0-9]+) restored=([0-9]+) unmapped=([0-9]+)\r?\n", body)
            if not finish or int(finish[1]) != mode:
                raise ValueError("cargador ELF: aborto faltante o salida inesperada")
            esr, pc, far = (int(value, 16) for value in finish.groups()[1:4])
            irq, restored, unmapped = map(int, finish.groups()[4:])
            if not esr & (1 << 25) or esr & 0x480 or pc % 4:
                raise ValueError("cargador ELF: síndrome de aborto inválido")
            ec, status, write = esr >> 26 & 0x3f, esr & 0x3f, bool(esr & 0x40)
            wanted = {1:(0x24, 7, False, WINDOW + 0x1fd000), 2:(0x24, 15, True, first_entry),
                      4:(0x24, 15, False, 0x08000004)}
            if mode == 3:
                if ec != 0x20 or status != 15 or pc != far or not WINDOW + 0x4000 <= far < WINDOW + 0x1fd000 or far % 4096:
                    raise ValueError("cargador ELF: ejecución NX no rechazada")
            elif (ec, status, write, far) != wanted[mode] or not WINDOW <= pc < WINDOW + 0x2000:
                raise ValueError("cargador ELF: fallo de protección incorrecto")
        if restored != remaining or unmapped != first_pages:
            raise ValueError("cargador ELF: páginas perdidas o traducciones activas")
        irq_total += irq
    return irq_total


def main() -> None:
    memory_mib = int(sys.argv[2]) if len(sys.argv) > 2 else 32
    probes = len(sys.argv) <= 3 or sys.argv[3] != "normal"
    command = [
        "qemu-system-aarch64",
        "-machine", "virt-8.2,virtualization=off,secure=off,gic-version=2",
        "-cpu", "cortex-a53",
        "-smp", "1",
        "-m", f"{memory_mib}M",
        "-nic", "none",
        "-display", "none",
        "-monitor", "none",
        "-serial", "stdio",
        "-no-reboot",
        "-kernel", sys.argv[1],
    ]
    try:
        result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                timeout=5, check=False)
    except subprocess.TimeoutExpired as stopped:
        output = stopped.stdout or b""
    else:
        print(result.stdout.decode("utf-8", errors="replace"))
        raise SystemExit(f"QEMU salió antes de tiempo (código {result.returncode})")

    print(output.decode("utf-8", errors="replace"))
    try:
        ticks = validate(output, memory_mib, probes)
    except ValueError as error:
        raise SystemExit(f"Fallo de prueba: {error}") from error
    print(f"SMOKE OK: {memory_mib} MiB, MMU, heap, scheduler, EL0, syscalls, procesos y VFS; " + (f"BRK/Data Abort/PMM/preempción/EL0/SVC/ELF/VFS/IRQ ({ticks} ticks)." if probes else "arranque normal sin autopruebas."))


if __name__ == "__main__":
    main()
