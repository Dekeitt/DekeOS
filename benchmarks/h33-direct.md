# H33 direct benchmark (pinned historical campaign)

Five NanoOS versions H29–H33, Zephyr 4.1.0, FreeRTOS 11.1.0, ThreadX 6.4.2,
and bare MMU on one runner. The five exact source SHAs are in h33_campaign.py
and the workflow; only disposable archive copies are instrumented. H33 is the
fixed snapshot ab746d7bc58906011045aee839bfa5ece572e1ce, even if main advances.

- Compute: 36 balanced rounds, nine profiles, 324 boots, 3,240 measured
  100,000-iteration assembly samples. Common assembly checksum verified.
- NanoOS only: 20 balanced rounds each for syscall, IPC and scheduler,
  five versions, 300 additional boots. Three ABI operations (1,000 calls
  per batch), verified 8/64-byte IPC round trips (4 per batch), and
  instrumented scheduler vector interval (not full task switch time).
- All raw samples and reports retained, median/p95/p99/max, per-boot
  medians, paired time ratios, wins, and max/min boot median spread.
  Spread >1.5 warns of host variability; no data discarded or significance claimed.

QEMU TCG wall time, single A53, distinct native machine/privilege profiles
(Zephyr GICv3/128 MiB, others GICv2/32 MiB). Batch percentiles are not
per-call latency bounds. RTOS semaphore and NanoOS isolated IPC semantics
are distinct; no cross-OS IPC or scheduler ranking, no physical-board claim.

Scheduler and IPC validation import the exact archived revision's validators in a
separate Python process, preserving their checks (H32 adds dirty-RAM proof, H35 moves
EL0). The workflow only runs by hand: every compared version is pinned.
