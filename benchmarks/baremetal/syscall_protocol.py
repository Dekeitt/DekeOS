"""Wire protocol for batched NanoOS production-ABI measurements."""
OPS = ("info-version", "write-zero", "unknown-id")
CALLS = 1000

def sample(line, samples):
    _, _, op, raw_ticks, raw_count = line.split()
    if op not in OPS or int(raw_count) != CALLS or int(raw_ticks) <= 0:
        raise ValueError("invalid syscall sample")
    samples.setdefault(op, []).append(int(raw_ticks))
    if len(samples[op]) > 11:
        raise ValueError("too many syscall samples")

def report(samples, frequency):
    if type(frequency) is not int or frequency <= 0 or set(samples) != set(OPS):
        raise ValueError("incomplete syscall report")
    if any(len(v) != 11 or any(type(t) is not int or t <= 0 for t in v) for v in samples.values()):
        raise ValueError("invalid syscall samples")
    return dict(schema=1, system="NanoOS-EL0", frequency=frequency, calls_per_batch=CALLS,
                operations={op:dict(warmup_ticks=samples[op][0], samples_ticks=samples[op][1:]) for op in OPS})
