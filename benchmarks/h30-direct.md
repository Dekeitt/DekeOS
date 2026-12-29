# Direct ARM64 RTOS compute campaign

The workflow `nanobench-h30-direct.yml` builds NanoOS H30 (51f4f3df015a85b5f59ca5280dd56b73e3c20913, profile nano) and H29 (profile nano-h29), FreeRTOS 11.1.0,
ThreadX 6.4.2 and Zephyr 4.1.0 plus a bare-metal MMU reference on one runner.
The initial H29 source is based on main 7ad7b057bcdbf4df5d26039cd81a6e0a7fc290f6.
Record the actual checked-out commit and source trees in the artifact.

Each profile runs the existing 100,000-iteration assembly workload with
validated checksum. Thirty rounds (five repetitions of the six-order
Williams design) yield 180 independent boots, 300 measured samples per
profile, plus warmup. Each profile appears five times in each position,
and each ordered adjacent pair occurs five times. Both the raw samples and
direct ratios of per-round boot medians are retained.

QEMU TCG with Cortex-A53, one vCPU; Zephyr's native profile uses GICv3 and
128 MiB; other profiles use GICv2 and 32 MiB. MMU, privilege and IRQ policy
are not identical. A ratio NanoOS/competitor below 1 means NanoOS used less
time. Report a warning if any boot-median max/min exceeds 1.5, without
discarding samples. It is descriptive, not a significance test.

This compares compute (not syscall, context-switch, IPC or real-time
latency). The latter require equivalent APIs and workloads; separate RTOS
semaphore and NanoOS isolated IPC timings must not be ranked as equivalent.
The results are not physical CPU cycles or hardware benchmarks.
