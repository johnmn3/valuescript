"""Runner CLI — execute measured cells and append JSONL records.

Usage:
  python3 -m membench.runner --box j-slaa-us --manifest data/manifest.json \
      --workload binary-trees --language c --variant rules-faithful \
      --budget-bytes 1073741824 --reps 5 --out data/cell.jsonl \
      --artifact fixtures/binarytrees -- ./binarytrees 21

On ssh boxes the artifacts are staged (by basename) into the box's
stage dir and the command runs there; reference staged files by their
relative name, as above. Locally the command runs in --cwd (default:
the current directory). Every record is schema-validated before it is
appended; raw BenchExec output for each rep is echoed to stderr.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import uuid
from datetime import datetime, timezone

from .executor import BoxConfig, Executor, MeasurementUnavailable
from .markers import MarkerError, parse_markers, phase_durations
from .schema import SchemaError, validate_record


def _git_blob_sha(path: str) -> str:
    proc = subprocess.run(
        ["git", "hash-object", path], capture_output=True, text=True, check=True
    )
    return proc.stdout.strip()


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def build_record(*, args, manifest, result, run_id, command, cwd) -> dict:
    phases, _clean = parse_markers(result["stdout_text"] or "")
    return {
        "schema_version": 1,
        "run_id": run_id,
        "recorded_at_utc": _utc_now(),
        "box": manifest["box"],
        "env_manifest_sha256": manifest["manifest_sha256"],
        "workload": args.workload,
        "language": args.language,
        "variant": args.variant,
        "budget_bytes": args.budget_bytes,
        "budget_x_min": args.budget_x_min,
        "command": command,
        "cwd": cwd,
        "phases": phase_durations(phases),
        "layer_a": {
            "peak_bytes": result["peak_bytes"],
            "wall_s": result["wall_s"],
            "cpu_s": result["cpu_s"],
            "minor_faults": None,  # BenchExec does not expose fault counters
            "major_faults": None,
            "exit_code": result["return_value"],
            "termination": result["termination"],
        },
        "layer_b": {
            "bytes_allocated": None,  # Lane B adapters fill these
            "allocations": None,
            "live_after_settle_bytes": None,
        },
        "adapter_quality": "none",
        "artifacts": [
            {"path": p, "git_blob_sha": _git_blob_sha(p)} for p in args.artifact
        ],
        "output_sha256": hashlib.sha256(
            (result["stdout_text"] or "").encode()
        ).hexdigest(),
    }


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--box", required=True, choices=["hatch", "j-slaa-us"])
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--workload", required=True)
    ap.add_argument("--language", required=True)
    ap.add_argument("--variant", default="rules-faithful",
                    choices=["rules-faithful", "idiomatic", "optimized"])
    ap.add_argument("--budget-bytes", type=int, required=True)
    ap.add_argument("--budget-x-min", type=float)
    ap.add_argument("--timelimit-s", type=int, default=300)
    ap.add_argument("--reps", type=int, default=1)
    ap.add_argument("--out", required=True, help="JSONL file to append to")
    ap.add_argument("--cwd", default=".")
    ap.add_argument("--artifact", action="append", default=[])
    ap.add_argument("command", nargs=argparse.REMAINDER,
                    help="command to measure, after --")
    args = ap.parse_args(argv)
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        ap.error("no command given (expected after --)")

    with open(args.manifest) as fh:
        manifest = json.load(fh)
    box = BoxConfig.by_name(args.box)
    if manifest["box"] != box.name:
        print(f"manifest box {manifest['box']!r} != --box {box.name!r}",
              file=sys.stderr)
        return 3
    executor = Executor(box)
    try:
        executor.require_capable()
    except MeasurementUnavailable as exc:
        print(str(exc), file=sys.stderr)
        print(f"diagnosis: {exc.diagnosis}", file=sys.stderr)
        return 2

    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    staged_dir = None
    run_prefix = uuid.uuid4().hex[:8]
    try:
        if box.ssh and args.artifact:
            staged_dir = executor.stage_files(f"gate-{run_prefix}", args.artifact)
            cwd = staged_dir
        else:
            cwd = args.cwd
        for rep in range(args.reps):
            run_id = f"{args.workload}-{args.language}-{run_prefix}-{rep:02d}"
            result = executor.execute(
                command, memlimit_bytes=args.budget_bytes,
                timelimit_s=args.timelimit_s, cwd=cwd, run_id=run_id,
            )
            if result["wall_s"] is None or (
                result["termination"] == "ok" and result["peak_bytes"] is None
            ):
                sidecar = f"{args.out}.raw-{run_id}.txt"
                with open(sidecar, "w") as fh:
                    fh.write(result["raw_log"])
                print(f"unparseable BenchExec result for {run_id} "
                      f"(wall_s={result['wall_s']}, "
                      f"peak_bytes={result['peak_bytes']}); "
                      f"raw log saved to {sidecar}", file=sys.stderr)
                return 3
            try:
                record = build_record(
                    args=args, manifest=manifest, result=result,
                    run_id=run_id, command=command, cwd=cwd,
                )
                validate_record(record)
            except (MarkerError, SchemaError) as exc:
                sidecar = f"{args.out}.raw-{run_id}.txt"
                with open(sidecar, "w") as fh:
                    fh.write(result["raw_log"])
                print(f"record rejected for {run_id}: {exc}; "
                      f"raw log saved to {sidecar}", file=sys.stderr)
                return 3
            with open(args.out, "a") as fh:
                fh.write(json.dumps(record, sort_keys=True) + "\n")
                fh.flush()
                os.fsync(fh.fileno())
            la = record["layer_a"]
            print(
                f"{run_id}: termination={la['termination']} "
                f"peak_bytes={la['peak_bytes']} wall_s={la['wall_s']}",
                file=sys.stderr,
            )
    finally:
        if staged_dir:
            executor.unstage(f"gate-{run_prefix}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
