import json
import sys
import time

from workloads import consume

workload, warmup, samples = sys.argv[1:]
for _ in range(int(warmup)):
    consume(workload)
for _ in range(int(samples)):
    start = time.perf_counter_ns()
    checksum = consume(workload)
    elapsed = time.perf_counter_ns() - start
    print(json.dumps({"ns": elapsed, "checksum": checksum}))
