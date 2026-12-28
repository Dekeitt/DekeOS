# Frozen NanoBench regression policies

No approved policies exist yet. Each file name is the SHA256 of the exact JSON pair [system, platform], as calculated by regression_policy.py. Never assemble data across architectures, virtual time models, hardware IDs, runner CPUs, QEMU versions or workload versions.

1. Select **at least 10 distinct, known-good commits** from successful CI artifacts for the exact platform, with the same normalized metrics. Record the run IDs in the review. No retry of the same commit counts as an independent commit. Choose 8+ training and 2+ chronological held-out reports.
2. Run `python3 benchmarks/regression_policy.py calibrate --profile tcg --train train/*.json --holdout holdout/*.json --out candidates`. For physical KVM use kvm; native board use native, and IA-32 deterministic instruction clock use ia32-icount (only with compatible normalized reports).
3. Review the baseline provenance, raw data, holdout and the individual limits; only an explicit reviewed commit may set approved=true and copy the candidate into this directory. Do not approve because a slower commit failed.
4. Existing provisional CI budgets remain active. CI checks the exact policy if it exists. Deterministic work increases fail. TCG tail/median violations warn; KVM/native/IA-32 instruction-clock p95 or median violations fail. p99 and max violations warn (not WCET proofs); establish separate deadline requirements for real-time safety.

The floor is a chosen starting margin (15% TCG, 5% KVM/native, 0% instruction clock); the actual limit also includes observed training maximum and 6 scaled MAD. These are engineering limits, not confidence bounds or certified hard real-time deadlines. Calibrated policies cannot be truthfully published until the independent matching runs are available.

## Same-host replay

`nanobench-calibration.yml` verifies the ten explicit compute-run IDs in calibration/compute-reference.json against GitHub Actions, asserts every SHA is an ancestor, and replays the ten archived guest sources on one host with the current canonical compute harness (8 training, 2 chronologically newer held-out commits, interleaved execution order). It retains raw matrix/syscall reports and normalized metrics for each commit. A holdout failure is an explicit failing run with a rejection report; a passing candidate is always `approved=false` and is not placed in this directory. One host session is not between-day hardware validation; review all values and provenance before freezing an exact platform policy.
