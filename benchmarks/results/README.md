# First verified ARM64 comparison

CI [52188399963](https://github.com/Dekeitt/nano-os/actions/runs/52188399963) passed. Raw ticks transcribed from job 161382103734, checksum identical. Median bare 304.76 us, NanoOS 259.96799999999996 us. Two large bare-metal outliers; p95/p99 are maxima with ten samples. No claim of intrinsic OS superiority. Earlier CI 52187859409 failed with incomplete serial benchmark; the newer workflow passed. Next: alternate multiple boots, capture host metadata, equalize memory attributes and IRQ conditions, then compare Zephyr on the same runner.

## Ten-pair campaign

[CI 52191973195](https://github.com/Dekeitt/nano-os/actions/runs/52191973195) and [kernel CI 52191973176](https://github.com/Dekeitt/nano-os/actions/runs/52191973176) passed. Median paired time ratio 1.013596204261503, reciprocal throughput 98.66%. All ten pairs retained, including pair 7 (1.58037). Initial sequential pair ratio 0.5820 illustrates why one pair is unreliable. Raw ticks remain in CI artifact; archived JSON contains console ratios only. No intrinsic overhead or hardware claim.

## MMU-enabled reference

[CI 52250030653](https://github.com/Dekeitt/nano-os/actions/runs/52250030653) passed, including validation of the MMU reference state and all 12 matrix rounds. Median paired time ratio bare/bare-mmu = 1.005041; NanoOS/bare-mmu = 1.011796 (relative throughput ≈98.83%). Raw samples and all rounds in [artifact 18029839996](https://github.com/Dekeitt/nano-os/actions/runs/52250030653/artifacts/18029839996). Archived ratios rounded to console precision. No assertion of physical CPU speed or isolated OS overhead.
