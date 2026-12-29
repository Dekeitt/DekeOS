# Frozen NanoBench regression policies

No approved policies exist yet. Each file name is the SHA256 of the exact JSON pair [system, platform], as calculated by regression_policy.py. Never assemble data across architectures, virtual time models, hardware IDs, runner CPUs, QEMU versions or workload versions.

1. Select **at least 10 distinct, known-good commits** from successful CI artifacts for the exact platform, with the same normalized metrics. Record the run IDs in the review. No retry of the same commit counts as an independent commit. Choose 8+ training and 2+ chronological held-out reports.
2. Run `python3 benchmarks/regression_policy.py calibrate --profile tcg --train train/*.json --holdout holdout/*.json --out candidates`. For physical KVM use kvm; native board use native, and IA-32 deterministic instruction clock use ia32-icount (only with compatible normalized reports).
3. Review the baseline provenance, raw data, holdout and the individual limits; only an explicit reviewed commit may set approved=true and copy the candidate into this directory. Do not approve because a slower commit failed.
4. Existing provisional CI budgets remain active. CI checks the exact policy if it exists. Deterministic work increases fail. TCG tail/median violations warn; KVM/native/IA-32 instruction-clock p95 or median violations fail. p99 and max violations warn (not WCET proofs); establish separate deadline requirements for real-time safety.

The floor is a chosen starting margin (15% TCG, 5% KVM/native, 0% instruction clock); the actual limit also includes observed training maximum and 6 scaled MAD. These are engineering limits, not confidence bounds or certified hard real-time deadlines. Calibrated policies cannot be truthfully published until the independent matching runs are available.

## Held-out commits and isolated spikes

A holdout above its limit rejects the candidate when it is a deterministic metric or a median. For p95, one commit is enough on KVM/native/IA-32; on TCG **both** held-out commits must exceed it. p99 and max never reject, matching their warning-only role in `check`. Every excess that does not reject is listed in the candidate as `holdout_findings` and printed as `NB CAL WARN`: the reviewer must read it. Limits themselves are computed as before.

Reason: in 22 hosted compute reports, 4-10% of independent boots had an isolated 1.2-4x spike. With spikes like those and no regression, simulation rejects 47-87% of calibrations under the former rule (any statistic, any commit), whatever the number of boots, and 3-13% under this one. A 20% slowdown is still always rejected; a tail growing to 35% of boots is rejected in 89% or more of cases. The cost: a tail regression present only in the newest commit is reported, not rejected.

## Same-host replay

`nanobench-calibration.yml` verifies the ten explicit compute-run IDs in calibration/compute-reference.json against GitHub Actions, asserts every SHA is an ancestor, and replays the ten archived guest sources on one host with the current canonical compute harness (8 training, 2 chronologically newer held-out commits, interleaved execution order). It retains raw matrix/syscall reports and normalized metrics for each commit. A holdout failure is an explicit failing run with a rejection report; a passing candidate is always `approved=false` and is not placed in this directory. One host session is not between-day hardware validation; review all values and provenance before freezing an exact platform policy.
