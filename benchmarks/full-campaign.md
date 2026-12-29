# Full NanoBench campaign

Update this file in a PR to request a complete hosted comparison across all
supported profiles. Results belong to the exact tested commit; do not copy old
measurements into the new campaign. Hardware/KVM requires an authorized
self-hosted ARM64 runner on main. Menuet64 requires a locally licensed OS image;
its hosted workflow checks only the original app and parser.

## 2026-12-29: H26 revalidation

- Re-run the functional kernel suite, compute, kernel/IPC, RTOS latency, x86
  references, historical replay and dashboard against the PR.
- Report direct paired compute ratios and absolute times, keeping old schema
  fields for historical readers.
- Add a production desktop benchmark comparing ReleaseSmall and ReleaseFast
  on 8 and 32 MiB, six balanced pairs per memory size, verifying nine exact
  screenshots and the entire disposable FAT image on every boot.
- Keep historical calibration separate from new measurements. Qualify
  emulation and host timing; no real-hardware claim.

Reconciliation: retain main's shared setup action, larger compute/syscall campaigns,
robust calibration and nonduplicated core workflow triggers from PR #28.
A diagnostic flags >1.5x max/min between independent boot medians. It is not
a pass/fail criterion or a substitute for replicated campaigns.
