# First verified ARM64 comparison

CI [52188399963](https://github.com/Dekeitt/nano-os/actions/runs/52188399963) passed. Raw ticks transcribed from job 161382103734, checksum identical. Median bare 304.76 us, NanoOS 259.96799999999996 us. Two large bare-metal outliers; p95/p99 are maxima with ten samples. No claim of intrinsic OS superiority. Earlier CI 52187859409 failed with incomplete serial benchmark; the newer workflow passed. Next: alternate multiple boots, capture host metadata, equalize memory attributes and IRQ conditions, then compare Zephyr on the same runner.
