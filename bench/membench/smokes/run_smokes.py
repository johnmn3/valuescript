#!/usr/bin/env python3
"""Phase 0 BenchExec smokes. RUN THIS ON THE BOX BEING TESTED.

  python3 smokes/run_smokes.py --box hatch     --evidence out.txt --summary out.json
  python3 smokes/run_smokes.py --box j-slaa-us --evidence out.txt --summary out.json

Smokes (plan Phase 0 gate):
  (a) capped allocator: 100 MiB touched allocation under a 150 MB cap
      must complete with a plausible cgroup peak (85-155 MB).
  (b) inherited-peak regression: this process first makes itself hold
      300 MiB, then measures /bin/true; the recorded peak must stay
      small (< 32 MiB). This is the getrusage failure mode, tested
      against the cgroup peak register the runner actually reads.
  (c) OOM classification: a 1024 MiB allocation under a 128 MB cap
      must be classified cgroup_oom.

If the box cannot measure at all, the smokes do not fake a pass: the
evidence file records the diagnosis and the JSON summary says
capable=false. Exit code is 0 whenever the smokes themselves ran;
the JSON is the verdict.
"""
import argparse
import json
import os
import sys
import time
from datetime import datetime, timezone

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from membench.executor import BoxConfig, Executor, MeasurementUnavailable  # noqa: E402

MB = 1024 * 1024
FIXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fixtures")
ALLOC = os.path.join(FIXTURES, "alloc_touch.py")


def _hold(mb: int):
    blocks, remaining = [], mb * MB
    while remaining > 0:
        n = min(4 * MB, remaining)
        b = bytearray(n)
        for off in range(0, n, 4096):
            b[off] = 1
        blocks.append(b)
        remaining -= n
    return blocks


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--box", required=True, choices=["hatch", "j-slaa-us"])
    ap.add_argument("--evidence", required=True)
    ap.add_argument("--summary", required=True)
    args = ap.parse_args()

    box = BoxConfig.hatch() if args.box == "hatch" else BoxConfig.server_local()
    executor = Executor(box)
    lines: list[str] = []
    summary: dict = {"box": args.box,
                     "recorded_at_utc": datetime.now(timezone.utc).isoformat(),
                     "smokes": {}}

    def log(s=""):
        lines.append(s)
        print(s, flush=True)

    log(f"membench Phase 0 smokes — box {args.box} — {summary['recorded_at_utc']}")
    capable = executor.capability()
    summary["capable"] = capable
    if not capable:
        summary["diagnosis"] = executor._diagnosis
        log(f"CAPABILITY: NO — {executor._diagnosis}")
        log("SMOKES SKIPPED: box cannot produce cgroup measurements.")
        _write(args, lines, summary)
        return 0
    log("CAPABILITY: YES (runexec produced a cgroup peak for /bin/true)")

    # (a) capped allocator peak
    res = executor.execute(
        ["python3", ALLOC, "--mb", "100"],
        memlimit_bytes=150 * MB, timelimit_s=120, run_id="smoke-a")
    peak = res["peak_bytes"]
    a_pass = (res["termination"] == "ok" and peak is not None
              and 85 * MB <= peak <= 155 * MB)
    summary["smokes"]["a_capped_allocator"] = {
        "pass": a_pass, "peak_bytes": peak, "wall_s": res["wall_s"],
        "termination": res["termination"]}
    log(f"(a) capped allocator: termination={res['termination']} "
        f"peak_bytes={peak} wall_s={res['wall_s']} -> {'PASS' if a_pass else 'FAIL'}")

    # (b) inherited-peak regression: hold 300 MiB in THIS process first
    held = _hold(300)
    try:
        res = executor.execute(["/bin/true"], memlimit_bytes=150 * MB,
                               timelimit_s=60, run_id="smoke-b")
    finally:
        del held
    peak = res["peak_bytes"]
    b_pass = peak is not None and peak < 32 * MB
    summary["smokes"]["b_inherited_peak"] = {
        "pass": b_pass, "peak_bytes": peak,
        "parent_held_bytes": 300 * MB, "termination": res["termination"]}
    log(f"(b) inherited peak: parent held 300 MiB, child /bin/true "
        f"peak_bytes={peak} -> {'PASS' if b_pass else 'FAIL'}")

    # (c) OOM classification
    res = executor.execute(
        ["python3", ALLOC, "--mb", "1024"],
        memlimit_bytes=128 * MB, timelimit_s=120, run_id="smoke-c")
    c_pass = res["termination"] == "cgroup_oom"
    summary["smokes"]["c_oom_classification"] = {
        "pass": c_pass, "peak_bytes": res["peak_bytes"],
        "termination": res["termination"],
        "termination_reason": res["termination_reason"],
        "return_value": res["return_value"]}
    log(f"(c) OOM classification: termination={res['termination']} "
        f"reason={res['termination_reason']} peak_bytes={res['peak_bytes']} "
        f"-> {'PASS' if c_pass else 'FAIL'}")

    summary["all_pass"] = all(s.get("pass") for s in summary["smokes"].values())
    log(f"ALL SMOKES: {'PASS' if summary['all_pass'] else 'FAIL'}")
    _write(args, lines, summary)
    return 0


def _write(args, lines, summary):
    with open(args.evidence, "w") as fh:
        fh.write("\n".join(lines) + "\n")
    with open(args.summary, "w") as fh:
        json.dump(summary, fh, indent=1, sort_keys=True)
        fh.write("\n")


if __name__ == "__main__":
    raise SystemExit(main())
