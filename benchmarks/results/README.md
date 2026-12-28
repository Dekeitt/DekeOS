# First verified ARM64 comparison

CI [52188399963](https://github.com/Dekeitt/nano-os/actions/runs/52188399963) passed. Raw ticks transcribed from job 161382103734, checksum identical. Median bare 304.76 us, NanoOS 259.96799999999996 us. Two large bare-metal outliers; p95/p99 are maxima with ten samples. No claim of intrinsic OS superiority. Earlier CI 52187859409 failed with incomplete serial benchmark; the newer workflow passed. Next: alternate multiple boots, capture host metadata, equalize memory attributes and IRQ conditions, then compare Zephyr on the same runner.

## Ten-pair campaign

[CI 52191973195](https://github.com/Dekeitt/nano-os/actions/runs/52191973195) and [kernel CI 52191973176](https://github.com/Dekeitt/nano-os/actions/runs/52191973176) passed. Median paired time ratio 1.013596204261503, reciprocal throughput 98.66%. All ten pairs retained, including pair 7 (1.58037). Initial sequential pair ratio 0.5820 illustrates why one pair is unreliable. Raw ticks remain in CI artifact; archived JSON contains console ratios only. No intrinsic overhead or hardware claim.

## MMU-enabled reference

[CI 52250030653](https://github.com/Dekeitt/nano-os/actions/runs/52250030653) passed, including validation of the MMU reference state and all 12 matrix rounds. Median paired time ratio bare/bare-mmu = 1.005041; NanoOS/bare-mmu = 1.011796 (relative throughput ≈98.83%). Raw samples and all rounds in [artifact 18029839996](https://github.com/Dekeitt/nano-os/actions/runs/52250030653/artifacts/18029839996). Archived ratios rounded to console precision. No assertion of physical CPU speed or isolated OS overhead.

## First production-ABI syscall campaign

[CI 52250713887](https://github.com/Dekeitt/nano-os/actions/runs/52250713887) passed. 150,000 measured calls and 15,000 warmup calls, five boots, validated returns. Median batch averages (ns/call): info-version 2192.160, write-zero 2223.984, ENOSYS 2194.312. Paired compute matrix NanoOS/bare-mmu 0.999510; bare/bare-mmu 0.999371. Raw sample ticks and distributions in [artifact 18032170987](https://github.com/Dekeitt/nano-os/actions/runs/52250713887/artifacts/18032170987). Not per-call percentile or physical hardware latency.

## First scheduler, IPC, footprint and idle campaign

[CI 52252240015](https://github.com/Dekeitt/nano-os/actions/runs/52252240015) passed. Instrumented scheduler vector window median 24.096 us, p95 52.352 us; IPC 8 B median 64.254 us/p95 100.436 us; 64 B median 65.458 us/p95 665.852 us (means of four RTTs). Both normal and IPC production profiles passed twice at every tested size 2/4/6/8/16/32 MiB. ELF bytes normal 25120/IPC 57912; PT_LOAD memory normal 40860/IPC 80220. Host QEMU idle CPU median and p95 below procfs tick resolution in 2 s windows. [Artifact 18030594740](https://github.com/Dekeitt/nano-os/actions/runs/52252240015/artifacts/18030594740) contains raw ticks and transcripts; numbers here are console summaries, not hardware measurements.

Second [CI 52252364331](https://github.com/Dekeitt/nano-os/actions/runs/52252364331) also passed. Identical memory sweep and ELF footprint, scheduler median/p95 41.136/62.864 us, IPC 8 B 88.272/96.640 us and 64 B 91.994/865.728 us. Idle host CPU median 0.499977% of one core. [Artifact 18031832671](https://github.com/Dekeitt/nano-os/actions/runs/52252364331/artifacts/18031832671). Runner variability is substantial: these are observations rather than evidence of a kernel regression.

## First verified FreeRTOS compute campaign

[CI 52253397825](https://github.com/Dekeitt/nano-os/actions/runs/52253397825) passed: pinned V11.1.0, scheduler proof (two ticks and two peer task runs), native GICv2 Cortex-A53, 12 balanced rounds. FreeRTOS/bare median paired time ratio 0.999126; NanoOS/bare 1.007056. Complete reports in [artifact 18033121369](https://github.com/Dekeitt/nano-os/actions/runs/52253397825/artifacts/18033121369). MMU/EL/IRQ differ; no generalized OS ranking. The first compute/syscall trend report also passed [CI 52253397864](https://github.com/Dekeitt/nano-os/actions/runs/52253397864), bootstrap (no prior successful main report), [artifact 18032681671](https://github.com/Dekeitt/nano-os/actions/runs/52253397864/artifacts/18032681671).

## First verified Zephyr compute campaign

[CI 52253802258](https://github.com/Dekeitt/nano-os/actions/runs/52253802258) passed. Zephyr v4.1.0 built with minimal libc and no outline atomics; standalone checksum and 12 balanced same-runner rounds passed. Zephyr/bare median paired time ratio 0.983082; NanoOS/bare 0.994525. [Artifact 18033855706](https://github.com/Dekeitt/nano-os/actions/runs/52253802258/artifacts/18033855706) includes raw samples, manifest, actual revisions and configuration. This checks compute in a running Zephyr main thread, not its scheduling latency; native GICv3/128 MiB differs from other machines (GICv2/32 MiB).

## First verified ThreadX compute campaign

[CI 52300292505](https://github.com/Dekeitt/nano-os/actions/runs/52300292505) passed: pinned 6.4.2, scheduler proof (two ticks and two peer runs), 12 balanced rounds. ThreadX/bare median paired time ratio 1.002580; NanoOS/bare 1.001949. [Artifact 18052426875](https://github.com/Dekeitt/nano-os/actions/runs/52300292505/artifacts/18052426875) holds raw reports. No hardware performance claim.

## First verified independent x86_64 reference

[CI 52300656778](https://github.com/Dekeitt/nano-os/actions/runs/52300656778) passed 6 protocol tests and 5 independent boots per clock model (50 measured samples each). TCG icount median/p95 400015/400015 virtual TSC ticks; TCG wall median/p95 247819/405548 ticks. [Artifact 18052586230](https://github.com/Dekeitt/nano-os/actions/runs/52300656778/artifacts/18052586230). These clock models are not interchangeable, nor comparable to ARM64 timings.

## First verified BareMetal OS x86_64 paired campaign

[CI 52301349310](https://github.com/Dekeitt/nano-os/actions/runs/52301349310) passed; Pure64 and kernel exact revisions fixed. Original shared payload entered from the running BareMetal kernel, and an independent Multiboot reference on the same q35/Westmere/256 MiB runner. Six paired rounds per clock mode, all checksums valid. Median paired time ratio BareMetal OS/bare 1.000000 (TCG icount), 1.001532 (TCG wall). Kernel binary 20480 B, loader 4096 B. [Artifact 18050249910](https://github.com/Dekeitt/nano-os/actions/runs/52301349310/artifacts/18050249910). Privileged compute, masked IRQ, different machine initialization and page tables; no direct comparison to NanoOS ARM64.

## First paired IPC receive-validation experiment

[CI 52301944558](https://github.com/Dekeitt/nano-os/actions/runs/52301944558) passed 18 host tests and 8 alternating pairs of independent boots. 320 measured RTTs per variant and size. Median paired candidate/control time ratios 0.942156 (8 B), 0.942026 (64 B); paired p95 ratios 0.960466 and 0.931251. Aggregate control/candidate median 69.304/65.376 and 70.104/66.240 us; aggregate p95 77.872/75.552 and 89.296/82.400 us. No timer-crossing flags in 1280 measured RTTs. [Artifact 18052004239](https://github.com/Dekeitt/nano-os/actions/runs/52301944558/artifacts/18052004239). Candidate removes only redundant full-range validation when a message already exists; copyToUser still validates every page of the full requested capacity before any write. After the first successful experiment the production receive path was updated, adding empty/nonempty invalid-cross-page smoke tests, with the control reconstructed only in a disposable archive. Revalidation of production and a second independent A/B are required before merging.

Second [IPC A/B CI 52302680232](https://github.com/Dekeitt/nano-os/actions/runs/52302680232) passed together with all other push workflows on 5948f5de. Paired median ratios 0.952928 (8 B), 0.955935 (64 B); paired p95 ratios 0.954187 and 0.941525. Aggregate p95 control/candidate 113.344/117.072 and 120.064/121.968 us: do not claim a robust tail reduction. [Artifact 18051194957](https://github.com/Dekeitt/nano-os/actions/runs/52302680232/artifacts/18051194957).

## IA-32 and KolibriOS

[CI 52309652780](https://github.com/Dekeitt/nano-os/actions/runs/52309652780) passed, including verified SHA256 of official 0.7.7.0-9286-g3bab28f5 image and native CPL3 proof. Four paired rounds per clock: Kolibri/bare median time ratio 1.000000 (TCG icount), 1.116712 (TCG wall). [Artifact 18055872370](https://github.com/Dekeitt/nano-os/actions/runs/52309652780/artifacts/18055872370). Menuet64 app and parser [CI 52310058062](https://github.com/Dekeitt/nano-os/actions/runs/52310058062) passed; no OS guest execution. Original app [artifact 18056081818](https://github.com/Dekeitt/nano-os/actions/runs/52310058062/artifacts/18056081818).

## First verified RTOS timer and semaphore latency campaign

[CI 52312988710](https://github.com/Dekeitt/nano-os/actions/runs/52312988710) passed all steps, with 36 validated serial logs (three OS × two profiles × six independent boots). The archived summary was independently regenerated from those logs and reconciled with the raw reports. [Artifact 18059035048](https://github.com/Dekeitt/nano-os/actions/runs/52312988710/artifacts/18059035048). TCG observations only; timer-service-to-thread windows are not identical vector-entry latency, configurations differ, and semaphore RTT is not NanoOS isolated IPC. Under CPU load p95 service-to-thread: FreeRTOS 84.368 us, ThreadX 44.480 us, Zephyr 37.280 us. Maximum absolute timer period errors: 3307.984, 1347.760, 736.912 us respectively.

## Verified IPC timer-phase A/B (send-direct)

[CI 52317035281](https://github.com/Dekeitt/nano-os/actions/runs/52317035281) passed sixteen independent boots, 640 measured RTTs (plus warmups). The archive was reconstructed by validating all sixteen serial logs and recomputing distributions; [artifact 18058093390](https://github.com/Dekeitt/nano-os/actions/runs/52317035281/artifacts/18058093390). Control medians 71.496/264.008 us (8 B far/near), 71.840/264.520 us (64 B far/near); 80/80 near 64 B control RTTs observed an IRQ, 0/80 far. Candidate near p95 increased (64 B 308.608→321.360 us), and the candidate far 64 B maximum was 874.336 us without observed IRQ. Reject production promotion of direct send. Timing is TCG; last observed EL0 IRQ handler timestamp is not physical interrupt arrival.

## IRQ same-context experiment

The new `ipc_irq_fast.py` A/B applies the candidate only to a disposable archive. Both variants retain production copy paths. When the peer is blocked with a pending receive and the running task has no pending receive, the candidate returns from the acknowledged timer IRQ without deactivating/reactivating the current validated address space; a ready peer still schedules normally. The packed timestamp/route and session counters validate the route, and the original IPC isolation, permission fault, memory accounting and revocation tests must still pass. No promotion without measured results and review.

## First same-context timer IRQ A/B

[CI 52353826163](https://github.com/Dekeitt/nano-os/actions/runs/52353826163) passed sixteen independent boots, all original isolation smoke tests and route proofs; archived summary independently regenerated from all sixteen raw logs. [Artifact 18072999132](https://github.com/Dekeitt/nano-os/actions/runs/52353826163/artifacts/18072999132). Near medians paired candidate/control 0.690503 (8 B), 0.748199 (64 B); paired p95 ratios 0.824604/0.836039. Far paired medians 1.055771/1.055034; candidate is not yet production. The candidate's 229 fast returns and 27 yielded IRQs are proven by counters across sessions. Observed IRQ-in-RTT counts differ between variants; all near deadlines crossed, but the latest recorded EL0 IRQ handler may not occur in the RTT. TCG tail variability remains. A second 12-pair campaign tests reproducibility.
