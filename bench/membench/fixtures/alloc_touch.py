#!/usr/bin/env python3
"""Known allocator fixture: allocate N MiB, touch every page, hold, report.

Used by the Phase 0 smokes: its allocation is analytically known, so the
cgroup peak BenchExec reports can be checked against it. Emits MEMBENCH
markers around the allocation so phase parsing is exercised too.
"""
import argparse
import sys
import time

CHUNK = 4 * 1024 * 1024


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mb", type=float, required=True)
    ap.add_argument("--hold-s", type=float, default=0.2)
    args = ap.parse_args()
    total = int(args.mb * 1024 * 1024)
    print(f"MEMBENCH execute START {time.monotonic_ns()}", flush=True)
    blocks = []
    remaining = total
    while remaining > 0:
        n = min(CHUNK, remaining)
        block = bytearray(n)
        for off in range(0, n, 4096):
            block[off] = 1
        blocks.append(block)
        remaining -= n
    if args.hold_s > 0:
        time.sleep(args.hold_s)
    print(f"ALLOCATED_BYTES {total}", flush=True)
    print(f"MEMBENCH execute STOP {time.monotonic_ns()}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
