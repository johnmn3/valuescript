#!/usr/bin/env python3
"""Phase-separation fixture: a 'compile' phase and an 'execute' phase
with known sleeps, delimited by MEMBENCH markers. The unit test asserts
the parsed execute duration contains only the execute sleep."""
import time

print(f"MEMBENCH compile START {time.monotonic_ns()}", flush=True)
time.sleep(0.25)
print(f"MEMBENCH compile STOP {time.monotonic_ns()}", flush=True)
print("some ordinary program output", flush=True)
print(f"MEMBENCH execute START {time.monotonic_ns()}", flush=True)
time.sleep(0.35)
print(f"MEMBENCH execute STOP {time.monotonic_ns()}", flush=True)
print("fixture done", flush=True)
