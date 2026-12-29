"""Prueba el oráculo del host con salidas deliberadamente sintéticas."""
import unittest
from boot_smoke import validate, validate_boot_memory

# No es un registro de ejecución; solo un fixture del protocolo esperado.
VALID = b"""NanoOS 0.1 | AArch64 / Zig
CPU: EL1; BSS: OK
NANO_BOOT_OK
VECTORS: VBAR=0x0000000040100800
EXC: BRK slot=4 ESR=0x00000000f2004e41 ELR=0x0000000040101400 FAR=0x0000000000000000 SPSR=0x00000000000003c5
NANO_EXCEPTION_OK
MEM: probe cases=10032
NANO_MEM_OK
DTB: size=104857 ram_regions=1 reserved_regions=0
BOOTMEM: reclaim=0 pages=0
PMM: total=8192 reserved=270 free=7922 bitmap=2048 capacity=4096
NANO_PMM_READY
PMM: probe_pages=7922 restored=7922
NANO_PMM_OK
MMU: layout text=0x0000000040100000 rodata=0x0000000040104000 data=0x0000000040106000 end=0x000000004010e000
MMU: root=0x000000004010f000 tables=8 pages=260 blocks=15 scratch=1 free=7913
MMU: SCTLR=0x0000000000cd183d TCR=0x00000000b5673520 MAIR=0x000000000000ff00 TTBR0=0x000000004010f000
NANO_MMU_READY
BOOTMEM: mappings verified
MMU: alias=0x0000000080000000 physical=0x000000004010e000 PAR=0xff0000004010e000
EXC: DATA_ABORT slot=4 ESR=0x000000009600004f ELR=0x0000000040101900 FAR=0x0000000080000000 SPSR=0x00000000000003c5
EXC: DATA_ABORT slot=4 ESR=0x000000009600004f ELR=0x0000000040101900 FAR=0x0000000040104000 SPSR=0x00000000000003c5
MMU: rodata=0x0000000040104000 unchanged
NANO_MMU_OK
HEAP: header=80 quantum=16 max_request=4016 pages=0 free=7913
NANO_HEAP_READY
HEAP: packed=3 peak_pages=3 exhausted=7910 restored=7913 pages=0 live=0 bytes=0
NANO_HEAP_OK
SCHED: slots=3 stack_pages=2 frame=352
NANO_SCHED_READY
SCHED: stack_a=0x0000000040118000 stack_b=0x000000004011a000 allocated=4 free=7909
GICv2: timer INTID=30
TIMER: frequency=62500000 Hz, rate=10 Hz
SCHED: switches=6 quanta_a=2 quanta_b=2 count_a=100 count_b=110 restored=7913
NANO_SCHED_OK
USER: map code=0xfffffffffe000000 code_pa=0x0000000040105000 data=0xfffffffffe002000 data_pa=0x0000000040118000 stack=0xfffffffffe004000 stack_pa=0x000000004011a000 frames=3 free=7910
USER: targets kernel=0x0000000040106020 mmio=0x0000000008000004 guard=0xfffffffffe001000
NANO_USER_READY
USER: fault step=1 slot=8 ESR=0x000000009200000f ELR=0xfffffffffe000040 FAR=0x0000000040106020 SPSR=0x0000000000000340
USER: fault step=2 slot=8 ESR=0x000000009200004f ELR=0xfffffffffe000044 FAR=0x0000000040106020 SPSR=0x0000000000000340
USER: fault step=3 slot=8 ESR=0x000000009200000f ELR=0xfffffffffe000048 FAR=0x0000000008000004 SPSR=0x0000000000000340
USER: fault step=4 slot=8 ESR=0x000000009200004f ELR=0xfffffffffe00004c FAR=0xfffffffffe000000 SPSR=0x0000000000000340
USER: fault step=5 slot=8 ESR=0x000000008200000f ELR=0xfffffffffe002000 FAR=0xfffffffffe002000 SPSR=0x0000000000000340
USER: fault step=6 slot=8 ESR=0x0000000092000007 ELR=0xfffffffffe000054 FAR=0xfffffffffe001000 SPSR=0x0000000000000340
USER: fault step=7 slot=8 ESR=0x000000009200000f ELR=0xfffffffffe000058 FAR=0x0000000040118000 SPSR=0x0000000000000340
USER: SVC slot=8 ESR=0x0000000056004e42 ELR=0xfffffffffe000070 FAR=0x0000000040118000 SPSR=0x0000000000000340
SYSCALL: begin abi=1 max_write=256
USER stdout: code
USER stdout: data
USER stdout: stack
SYSCALL: result calls=29 ok=8 errors=20 bytes=55 exit=42 irq=1 free=7910
USER: return el=1 faults=7 irq=1 data=28225 restored=7913 unmapped=3
NANO_USER_OK
NANO_SYSCALL_OK
VFS: ready files=1 slots=4 fds=4 capacity=512 store=2192 table=24
PROC: rollback attempts=7 invalid=2 restored=7913
PROC: run mode=0 entry=0xfffffffffe000000 pages=6 frames=7 free=7906
ELF stdout: hello
ELF cross: OK
VFS user: OK
PROC: exit mode=0 status=23 irq=1 restored=7913 unmapped=6
VFS: reaped mode=0 closed=2 remaining=0
PROC: run mode=1 entry=0xfffffffffe000000 pages=6 frames=7 free=7906
PROC: fault mode=1 esr=0x0000000092000007 pc=0xfffffffffe000020 far=0xfffffffffe1fd000 irq=0 restored=7913 unmapped=6
VFS: reaped mode=1 closed=1 remaining=0
PROC: run mode=2 entry=0xfffffffffe000000 pages=6 frames=7 free=7906
PROC: fault mode=2 esr=0x000000009200004f pc=0xfffffffffe000024 far=0xfffffffffe000000 irq=0 restored=7913 unmapped=6
VFS: reaped mode=2 closed=1 remaining=0
PROC: run mode=3 entry=0xfffffffffe000000 pages=6 frames=7 free=7906
PROC: fault mode=3 esr=0x000000008200000f pc=0xfffffffffe005000 far=0xfffffffffe005000 irq=0 restored=7913 unmapped=6
VFS: reaped mode=3 closed=1 remaining=0
PROC: run mode=4 entry=0xfffffffffe000000 pages=6 frames=7 free=7906
PROC: fault mode=4 esr=0x000000009200000f pc=0xfffffffffe000028 far=0x0000000008000004 irq=0 restored=7913 unmapped=6
VFS: reaped mode=4 closed=1 remaining=0
PROC: run mode=0 entry=0xfffffffffe000000 pages=6 frames=7 free=7906
ELF stdout: hello
ELF cross: OK
VFS user: OK
PROC: exit mode=0 status=23 irq=1 restored=7913 unmapped=6
VFS: reaped mode=0 closed=2 remaining=0
NANO_PROCESS_OK
VFS: final files=4 handles=0 restored=7913
NANO_VFS_OK
TIMER: IRQ count=11
NANO_TIMER_OK
"""


class TestValidator(unittest.TestCase):
    def test_valid(self):
        self.assertEqual(validate(VALID.replace(b"\n", b"\r\n")), 11)

    def test_reclaimed_frames(self):
        reused = (VALID.replace(b"reclaim=0 pages=0", b"reclaim=1 pages=255")
                  .replace(b"reserved=270 free=7922", b"reserved=15 free=8177")
                  .replace(b"probe_pages=7922 restored=7922", b"probe_pages=8177 restored=8177")
                  .replace(b"NANO_PMM_READY\n", b"NANO_PMM_READY\nBOOTMEM: poison verified\n")
                  .replace(b"root=0x000000004010f000 tables=8 pages=260 blocks=15 scratch=1 free=7913",
                           b"root=0x0000000040002000 tables=8 pages=515 blocks=15 scratch=1 free=8168"))
        memory = validate_boot_memory(reused, 32, True, expected_reclaim=1)
        self.assertEqual(memory["remaining"], 8168)
        self.assertTrue(memory["frame"](0x40001000))
        self.assertFalse(memory["frame"](0x40000000))
        self.assertFalse(memory["frame"](0x400ff000, 2))
        self.assertFalse(memory["frame"](0x40100000))
        self.assertTrue(memory["frame"](0x4010e000))
        for bad in (reused.replace(b"40002000 tables=", b"40000000 tables="),
                    reused.replace(b"pages=255", b"pages=256"),
                    reused.replace(b"reserved_regions=0", b"reserved_regions=1"),
                    reused.replace(b"BOOTMEM: poison verified\n", b""),
                    reused.replace(b"BOOTMEM: mappings verified\n", b"")):
            with self.assertRaises(ValueError):
                validate_boot_memory(bad, 32, True)
        with self.assertRaises(ValueError):
            validate_boot_memory(reused, 32, True, expected_reclaim=0)

    def test_missing_marker(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"NANO_EXCEPTION_OK\n", b""))

    def test_wrong_syndrome(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"f2004e41", b"f2000000"))

    def test_unaligned_table(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"40100800", b"40100804"))

    def test_not_enough_irqs(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"count=11", b"count=10"))

    def test_fatal_after_success(self):
        with self.assertRaises(ValueError):
            validate(VALID + b"FATAL EXCEPTION: unexpected\n")

    def test_pmm_incomplete(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"restored=7922", b"restored=7921"))

    def test_wrong_ram(self):
        with self.assertRaises(ValueError):
            validate(VALID, 64)

    def test_bad_layout(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"data=0x0000000040106000", b"data=0x0000000040106001"))

    def test_bad_fault(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"9600004f", b"96000047"))

    def test_bad_par(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"ff0000004010e000", b"ff0000004010f000"))

    def test_table_accounting(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"free=7913", b"free=7914"))

    def test_normal(self):
        normal = b"\n".join(line for line in VALID.splitlines() if not line.startswith((
            b"EXC: ", b"NANO_EXCEPTION_OK", b"MEM: probe", b"NANO_MEM_OK", b"PMM: probe_pages=", b"NANO_PMM_OK",
            b"BOOTMEM: mappings verified", b"BOOTMEM: poison verified", b"MMU: alias=", b"MMU: rodata=", b"NANO_MMU_OK", b"HEAP: packed=", b"NANO_HEAP_OK", b"SCHED: stack_a=", b"SCHED: switches=", b"NANO_SCHED_OK", b"USER: ", b"USER stdout:", b"SYSCALL: ", b"NANO_USER_READY", b"NANO_USER_OK", b"NANO_SYSCALL_OK", b"PROC: ", b"ELF stdout:", b"ELF cross:", b"NANO_PROCESS_OK", b"VFS:", b"VFS user:", b"NANO_VFS_OK", b"TIMER: IRQ count=", b"NANO_TIMER_OK",
        ))) + b"\nNANO_IDLE_READY\n"
        normal = normal.replace(b"tables=8 pages=260 blocks=15 scratch=1 free=7913",
                                b"tables=6 pages=259 blocks=15 scratch=0 free=7916")
        normal = normal.replace(b"max_request=4016 pages=0 free=7913", b"max_request=4016 pages=0 free=7916")
        self.assertEqual(validate(normal, probes=False), 0)
        with self.assertRaises(ValueError):
            validate(VALID, probes=False)

    def test_bad_heap_initial(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"header=80", b"header=96"))

    def test_heap_exhaustion_and_recovery(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"exhausted=7910", b"exhausted=7909"))
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"restored=7913 pages=0", b"restored=7912 pages=1"))

    def test_heap_live_objects(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"live=0 bytes=0", b"live=1 bytes=16"))

    def test_scheduler_missing(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"NANO_SCHED_OK\n", b""))

    def test_scheduler_stack_overlap_alignment(self):
        for addr in (b"40119000", b"4011a001", b"4010f000", b"4010e000", b"42000000"):
            with self.subTest(addr=addr), self.assertRaises(ValueError):
                validate(VALID.replace(b"4011a000", addr))

    def test_scheduler_stack_accounting(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"allocated=4 free=7909", b"allocated=4 free=7908"))
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"count_b=110 restored=7913", b"count_b=110 restored=7912"))

    def test_scheduler_no_progress_or_unfair(self):
        for old, new in ((b"count_a=100", b"count_a=0"), (b"quanta_b=2", b"quanta_b=1"),
                         (b"switches=6", b"switches=5")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_window_translation_control(self):
        for bad in (b"b5e73520", b"b5273520", b"b5993520"):  # EPD1=1, A1=0 y la anterior
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                validate(VALID.replace(b"b5673520", bad))

    def test_user_missing(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"NANO_USER_OK\n", b""))

    def test_user_map(self):
        for old, new in ((b"code_pa=0x0000000040105000", b"code_pa=0x0000000040106000"),
                         (b"data_pa=0x0000000040118000", b"data_pa=0x000000004011a000"),
                         (b"frames=3 free=7910", b"frames=3 free=7911")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_user_fault_origin_and_syndrome(self):
        for old, new in ((b"000000009200004f", b"000000009200000f"),
                         (b"000000008200000f", b"000000009200000f"),
                         (b"0000000000000340", b"0000000000000345"),
                         (b"USER: fault step=7", b"USER: fault step=6"),
                         (b"ELR=0xfffffffffe000054", b"ELR=0xfffffffffe000050")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_user_return(self):
        for old, new in ((b"irq=1 data=28225", b"irq=0 data=28225"),
                         (b"restored=7913 unmapped=3", b"restored=7912 unmapped=3"),
                         (b"unmapped=3", b"unmapped=2"),
                         (b"56004e42", b"56004e43")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_syscall_missing(self):
        for marker in (b"NANO_SYSCALL_OK\n", b"SYSCALL: begin abi=1 max_write=256\n"):
            with self.subTest(marker=marker), self.assertRaises(ValueError):
                validate(VALID.replace(marker, b""))

    def test_syscall_results(self):
        for old, new in ((b"calls=29 ok=8", b"calls=28 ok=8"),
                         (b"errors=20 bytes=55", b"errors=19 bytes=55"),
                         (b"exit=42 irq=1", b"exit=0 irq=1"),
                         (b"exit=42 irq=1", b"exit=42 irq=0"),
                         (b"irq=1 free=7910", b"irq=1 free=7909"),
                         (b"max_write=256", b"max_write=512")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_syscall_output(self):
        for changed in (VALID.replace(b"USER stdout: stack\n", b"USER stdout: xxx\n"),
                        VALID.replace(b"USER stdout: data\n", b"USER stdout: data\nleak\n"),
                        VALID.replace(b"USER stdout: code\n", b"USER stdout: code\nUSER stdout: code\n")):
            with self.assertRaises(ValueError):
                validate(changed)

    def test_process_rollback_accounting(self):
        for old, new in ((b"attempts=7 invalid=2", b"attempts=6 invalid=2"),
                         (b"frames=7 free=7906", b"frames=7 free=7905"),
                         (b"restored=7913 unmapped=6", b"restored=7912 unmapped=6"),
                         (b"restored=7913 unmapped=6", b"restored=7913 unmapped=5")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_process_faults_and_stdout(self):
        for old, new in ((b"status=23 irq=1", b"status=0 irq=1"),
                         (b"status=23 irq=1", b"status=23 irq=0"),
                         (b"000000009200004f", b"000000009200000f"),
                         (b"far=0xfffffffffe1fd000", b"far=0xfffffffffe1fe000"),
                         (b"ELF cross: OK", b"ELF cross: NO"),
                         (b"NANO_PROCESS_OK\n", b"")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_vfs_reap(self):
        for old, new in ((b"closed=2 remaining=0", b"closed=1 remaining=0"),
                         (b"closed=1 remaining=0", b"closed=1 remaining=1"),
                         (b"VFS user: OK\n", b"VFS user: FAIL\n"),
                         (b"VFS: reaped mode=4", b"VFS: reaped mode=3")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_vfs_budget(self):
        for old, new in ((b"capacity=512 store=2192", b"capacity=1024 store=2192"),
                         (b"store=2192", b"store=8192"),
                         (b"files=4 handles=0", b"files=3 handles=0"),
                         (b"handles=0 restored=7913", b"handles=0 restored=7912"),
                         (b"NANO_VFS_OK\n", b"")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                validate(VALID.replace(old, new))

    def test_wrong_origin(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"00000000000003c5", b"00000000000003c0"))


if __name__ == "__main__":
    unittest.main()
