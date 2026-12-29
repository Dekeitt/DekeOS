# H26 full hosted rerun — 2026-12-29

Exact tested head: [573bd62a4effe9535c909a7136ffcdb4e963e84d](https://github.com/Dekeitt/nano-os/commit/573bd62a4effe9535c909a7136ffcdb4e963e84d),
PR #29 (before reconciling with PR #28). All 17 PR workflows passed; this
is a console-derived summary, not a replacement for raw JSON/log artifacts.
All values are QEMU TCG observations; host times include emulator startup.
Do not compare absolute times across runners or architectures.

## ARM64 compute

100000 integer iterations, 12 balanced rounds per 3-profile campaign
(120 samples/profile; 10 correlated samples/boot). Times in us; ratios
are median **of directly paired boot median time ratios**, not a ratio
of global medians.

| Workflow | Reference / competitor median | Nano median | Nano/competitor paired ratio |
|---|---:|---:|---:|
| [FreeRTOS](https://github.com/Dekeitt/nano-os/actions/runs/52425329942) | 260.592 | 260.552 | 1.000660 |
| [ThreadX](https://github.com/Dekeitt/nano-os/actions/runs/52425329869) | 260.904 | 260.760 | 0.999923 |
| [Zephyr](https://github.com/Dekeitt/nano-os/actions/runs/52425329904) | 304.184 | 305.768 | 1.035324 |
| [ARM64 push](https://github.com/Dekeitt/nano-os/actions/runs/52425303179) bare-mmu | 260.704 | 260.592 | 0.999248 |
| [ARM64 PR](https://github.com/Dekeitt/nano-os/actions/runs/52425329953) bare-mmu | 133.864 | 490.256 | 1.458022 |

The PR's bare (MMU off) median was 133.304 us and Nano/bare ratio 3.717052;
the independent push bare median was 260.528 us, Nano/bare 0.999601.
The PR's bare-mmu p95 was 503.248 us. Historical replay also exhibited
large boot-to-boot variations. Retain the apparently anomalous campaign;
do not generalize its ratio or discard samples. Shared-host factors are a
hypothesis, not a verified cause. No calibration policy is approved.

## Production desktop

[Production run](https://github.com/Dekeitt/nano-os/actions/runs/52425329999),
6 balanced pairs per memory setting, 24 independent boots,
216 exact pixel comparisons, all disk SHA-256 equal to
`e3a2ecb2e9a7f85b19cff1551a6c561f26a2b3f9ddfda8145226408e2d448626`.

| RAM | Mode | First frame median / p95 (ms) | Session median / p95 (ms) |
|---|---|---:|---:|
| 8 MiB | Small | 39.237 / 48.513 | 446.270 / 508.690 |
| 8 MiB | Fast | 50.570 / 52.743 | 468.424 / 928.075 |
| 32 MiB | Small | 38.674 / 39.245 | 447.201 / 451.123 |
| 32 MiB | Fast | 50.105 / 51.170 | 468.880 / 471.281 |

Fast/Small paired first-frame ratios 1.294318 (8 MiB) and 1.300447
(32 MiB); paired session ratios 1.051715 and 1.047483.
Six observations per mode means the p95 equals the maximum.

## Kernel / IPC / FAT / console

[Kernel PR](https://github.com/Dekeitt/nano-os/actions/runs/52425330058):
scheduler vector window 23.312 us median / 41.840 p95,
IPC 8 B 72.828 / 120.736 us, 64 B 79.710 / 358.800 us;
two functional production profiles passed at 2 MiB.
Normal ELF 25120 B / PT_LOAD memory 41092 B; IPC ELF 49720 B /
PT_LOAD memory 70188 B. [Independent push](https://github.com/Dekeitt/nano-os/actions/runs/52425303145):
scheduler 41.632 us, IPC 8/64 B 86.402/86.184 us medians. No hardware claim.

[Kernel AArch64 CI](https://github.com/Dekeitt/nano-os/actions/runs/52425329914):
126/126 build steps, 88/88 Zig tests in each mode, 52 Python tests,
43 NanoBench tests, 460 normalized metrics.
Minimal boot 18.832 ms (64 MiB), storage boot 24.770 ms (64 MiB),
shell/storage reply 0.10/0.11 ms median (host), FAT cached mount/read
700 B ReleaseSmall 51.885/30.223 us and ReleaseFast 89.376/50.164 us.
FAT budgets unchanged 4/2 cached sectors vs 14/6 uncached.
Instructions with mem-asm on/off at first frame 1199221/5323419.

Syscall medians in us (batch means): PR info-version 1.381152, write-zero
1.407312, unknown-ID 1.374112; push 1.818344, 1.911288, 1.822376.
Different hosts; not individual syscall percentiles.

## External latencies and experimental candidates

[RTOS latency](https://github.com/Dekeitt/nano-os/actions/runs/52425329990)
under CPU load: semaphore round trip medians FreeRTOS/ThreadX/Zephyr
30.720/0.768/1.328 us; timer service-to-thread 40.824/20.864/16.376 us.
Do not equate semaphore or timer service with isolated NanoOS IPC.

[IPC A/B](https://github.com/Dekeitt/nano-os/actions/runs/52425330465):
receive-validation median paired ratios 0.961576 / 0.958839 (8/64 B),
send-direct 0.988026 / 0.990579; tails mixed.
[Timer phase](https://github.com/Dekeitt/nano-os/actions/runs/52425330868):
send-direct near 8/64 B ratios 0.996732/0.981856.
[IRQ fast-return](https://github.com/Dekeitt/nano-os/actions/runs/52425330325):
near median ratios 0.908350/0.926122, far 1.029720/1.025328.
64 B near max increased from 1999.536 to 2589.632 us. Do not promote candidates.

[KolibriOS](https://github.com/Dekeitt/nano-os/actions/runs/52425329893)
icount/wall paired time ratios 1.000000/1.013261.
[BareMetal OS](https://github.com/Dekeitt/nano-os/actions/runs/52425329889)
1.000000/1.008529. Separate x86 profiles, no direct ARM64 ranking.
[Menuet64](https://github.com/Dekeitt/nano-os/actions/runs/52425330250)
app/parser only; no licensed OS guest executed.
[Historical replay](https://github.com/Dekeitt/nano-os/actions/runs/52425329884)
created an unapproved candidate only. No physical ARM64 run.
