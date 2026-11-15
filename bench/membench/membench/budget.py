"""Layer C driver — minimum-budget search + budget sweep (plan 4.3).

Composes Lane A's Executor directly; runner.py stays untouched. Three
subcommands, all appending schema-validated section-4.4 records to one
JSONL and one stdout sidecar per run (named by run_id) to a sidecar
directory:

  search  binary-search the smallest cgroup budget that completes
          correctly (termination ok AND result-lines checksum match),
          1 MiB granularity, then confirm with 3 consecutive passes.
  sweep   reps at 1.0/1.25/1.5/2/3/4/6 x a known minimum.
  run     reps at one explicit budget (nominal / instrumented /
          iterative cells); budget_x_min filled when --minimum given.

Correctness oracle: the sha256 of the program's stdout with harness
lines removed (lines starting with "MEMBENCH ", "MBLB ", "MBITER "),
reconstructed with a trailing newline — for programs printing no
harness lines this equals the record's raw output_sha256, which is
how the Lane A gate checksum is reused as the C cell's expectation.

Layer B ingestion: a measured program may print
  MBLB bytes_allocated=<int> allocations=<int> live_after_settle_bytes=<int>
and the values land in the record's layer_b; absent keys stay null,
never fabricated. adapter_quality comes from --adapter-quality.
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

MIB = 1024 * 1024
SWEEP_MULTIPLES = (1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 6.0)
_HARNESS_PREFIXES = ("MEMBENCH ", "MBLB ", "MBITER ")


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _git_blob_sha(path: str) -> str:
    proc = subprocess.run(
        ["git", "hash-object", path], capture_output=True, text=True, check=True
    )
    return proc.stdout.strip()


def _strip_benchexec_header(lines: list) -> list:
    """Drop BenchExec's output-file header: the echoed command line,
    blank lines, and a dashes separator, all before the program's own
    stdout. Lane A's raw output_sha256 covers the whole file (header
    included); result checksums cover the program's stdout only, so
    they compare directly against independently published port
    checksums (Lane C's READMEs)."""
    for idx, ln in enumerate(lines[:8]):
        if len(ln) >= 10 and set(ln) == {"-"}:
            rest = lines[idx + 1:]
            while rest and rest[0] == "":
                rest = rest[1:]
            return rest
    return lines


def clean_stdout(text: str) -> str:
    """Program stdout with the BenchExec header and harness lines
    removed (the correctness view)."""
    body = _strip_benchexec_header((text or "").splitlines())
    lines = [ln for ln in body if not ln.startswith(_HARNESS_PREFIXES)]
    return "\n".join(lines) + ("\n" if lines else "")


def clean_sha256(text: str) -> str:
    return hashlib.sha256(clean_stdout(text).encode()).hexdigest()


_MBLB_KEYS = ("bytes_allocated", "allocations", "live_after_settle_bytes")


def parse_mblb(text: str) -> dict:
    """Last MBLB line wins; returns {key: int|None} for the schema keys."""
    out = {k: None for k in _MBLB_KEYS}
    for ln in (text or "").splitlines():
        if ln.startswith("MBLB "):
            for tok in ln[5:].split():
                if "=" in tok:
                    k, v = tok.split("=", 1)
                    if k in out:
                        try:
                            out[k] = int(v)
                        except ValueError:
                            pass
    return out


class Cell:
    """One measured cell: identity + how to run it + what correct is."""

    def __init__(self, *, workload, language, variant, command, artifacts,
                 expected_clean_sha256, adapter_quality, timelimit_s):
        self.workload = workload
        self.language = language
        self.variant = variant
        self.command = command
        self.artifacts = artifacts
        self.expected_clean_sha256 = expected_clean_sha256
        self.adapter_quality = adapter_quality
        self.timelimit_s = timelimit_s

    def result_ok(self, result) -> bool:
        if result["termination"] != "ok":
            return False
        if self.expected_clean_sha256 is None:
            return True
        return clean_sha256(result["stdout_text"] or "") == self.expected_clean_sha256


class Campaign:
    """Executes runs for one cell on one box; appends records/sidecars."""

    def __init__(self, *, box, manifest, cell, out_path, sidecar_dir,
                 session_prefix=None, executor=None, build_cmd=None):
        self.box = box
        self.manifest = manifest
        self.cell = cell
        self.out_path = out_path
        self.sidecar_dir = sidecar_dir
        self.prefix = session_prefix or uuid.uuid4().hex[:8]
        self.executor = executor or Executor(box)
        self.build_cmd = build_cmd
        self.seq = 0
        self.staged_dir = None
        os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
        os.makedirs(sidecar_dir, exist_ok=True)

    # -- lifecycle ------------------------------------------------------
    def __enter__(self):
        self.executor.require_capable()
        if self.box.ssh and self.cell.artifacts:
            self.staged_dir = self.executor.stage_files(
                f"pilot-{self.prefix}", self.cell.artifacts)
        if self.build_cmd:
            # One unmeasured build step inside the run directory (e.g.
            # compiling a staged source with the box's own toolchain,
            # so binaries match the measured box exactly).
            if self.box.ssh:
                proc = self.executor._ssh(
                    ["bash", "-c",
                     f"cd {self.staged_dir or '.'} && {self.build_cmd}"],
                    check=False)
                if proc.returncode != 0:
                    raise RuntimeError(
                        f"build-cmd failed on {self.box.name}: "
                        f"{proc.stdout} {proc.stderr}")
            else:
                subprocess.run(self.build_cmd, shell=True, cwd=self.cwd,
                               check=True)
        return self

    def __exit__(self, *exc):
        if self.staged_dir:
            self.executor.unstage(f"pilot-{self.prefix}")
        return False

    @property
    def cwd(self):
        return self.staged_dir or "."

    # -- one run ----------------------------------------------------------
    def run(self, *, budget_bytes, budget_x_min, tag) -> tuple[dict, dict]:
        """Execute once; append the record + sidecar; return (record, result)."""
        self.seq += 1
        run_id = (f"{self.cell.workload}-{self.cell.language}-"
                  f"{self.prefix}-{tag}{self.seq:02d}")
        result = self.executor.execute(
            self.cell.command, memlimit_bytes=budget_bytes,
            timelimit_s=self.cell.timelimit_s, cwd=self.cwd, run_id=run_id,
        )
        stdout = result["stdout_text"] or ""
        try:
            phases, _clean = parse_markers(stdout)
            phase_map = phase_durations(phases)
        except MarkerError:
            phase_map = {}
        record = {
            "schema_version": 1,
            "run_id": run_id,
            "recorded_at_utc": _utc_now(),
            "box": self.manifest["box"],
            "env_manifest_sha256": self.manifest["manifest_sha256"],
            "workload": self.cell.workload,
            "language": self.cell.language,
            "variant": self.cell.variant,
            "budget_bytes": budget_bytes,
            "budget_x_min": budget_x_min,
            "command": self.cell.command,
            "cwd": self.cwd,
            "phases": phase_map,
            "layer_a": {
                "peak_bytes": result["peak_bytes"],
                "wall_s": result["wall_s"],
                "cpu_s": result["cpu_s"],
                "minor_faults": None,
                "major_faults": None,
                "exit_code": result["return_value"],
                "termination": result["termination"],
            },
            "layer_b": parse_mblb(stdout),
            # The pass verdict (termination ok AND result checksum
            # matched) and the result checksum itself, persisted in
            # the record: a table that counts a run as passing must
            # be able to prove it from the record alone. Proposed
            # schema-v1.1 field (additive; Lane A records lack it and
            # derive falls back to termination-only for those).
            "result": {
                "ok": self.cell.result_ok(result),
                "clean_sha256": clean_sha256(stdout),
            },
            "adapter_quality": self.cell.adapter_quality,
            "artifacts": [
                {"path": p, "git_blob_sha": _git_blob_sha(p)}
                for p in self.cell.artifacts
            ],
            "output_sha256": hashlib.sha256(stdout.encode()).hexdigest(),
        }
        validate_record(record)
        sidecar = os.path.join(self.sidecar_dir, f"{run_id}.stdout.txt")
        with open(sidecar, "w") as fh:
            fh.write(stdout)
        with open(self.out_path, "a") as fh:
            fh.write(json.dumps(record, sort_keys=True) + "\n")
            fh.flush()
            os.fsync(fh.fileno())
        la = record["layer_a"]
        print(
            f"{run_id}: termination={la['termination']} "
            f"peak_bytes={la['peak_bytes']} wall_s={la['wall_s']} "
            f"budget={budget_bytes} ok={self.cell.result_ok(result)}",
            file=sys.stderr,
        )
        return record, result


def search_minimum(campaign: Campaign, *, default_budget, floor_bytes,
                   granularity=MIB, confirm_reps=3) -> dict:
    """Binary-search the minimum passing budget; confirm; return a
    summary dict {minimum_bytes, largest_failing_bytes, probes}.
    Raises RuntimeError if the default budget itself does not pass."""
    cell = campaign.cell
    _rec, res = campaign.run(budget_bytes=default_budget,
                             budget_x_min=None, tag="nom")
    if not cell.result_ok(res):
        raise RuntimeError(
            f"default budget {default_budget} did not pass "
            f"(termination={res['termination']}); cell is broken, "
            "not tight — stopping the search")
    probes = [(default_budget, True)]
    lo = floor_bytes
    _r, res = campaign.run(budget_bytes=lo, budget_x_min=None, tag="min")
    lo_ok = cell.result_ok(res)
    probes.append((lo, lo_ok))
    if lo_ok:
        return {"minimum_bytes": lo, "largest_failing_bytes": None,
                "probes": probes, "note": "floor budget already passes"}
    hi = default_budget
    while hi - lo > granularity:
        mid = ((lo + hi) // 2 // granularity) * granularity
        if mid <= lo:
            mid = lo + granularity
        if mid >= hi:
            break
        _r, res = campaign.run(budget_bytes=mid, budget_x_min=None, tag="min")
        ok = cell.result_ok(res)
        probes.append((mid, ok))
        if ok:
            hi = mid
        else:
            lo = mid
    for _ in range(confirm_reps):
        _r, res = campaign.run(budget_bytes=hi, budget_x_min=None, tag="cfm")
        if not cell.result_ok(res):
            raise RuntimeError(
                f"confirmation failed at searched minimum {hi} "
                f"(termination={res['termination']}); minimum is "
                "unstable — rerun the search in a quieter window")
        probes.append((hi, True))
    return {"minimum_bytes": hi, "largest_failing_bytes": lo,
            "probes": probes, "note": ""}


def sweep(campaign: Campaign, *, minimum_bytes, reps,
          multiples=SWEEP_MULTIPLES) -> list[int]:
    """Run reps at each multiple of the minimum; return the budgets used."""
    budgets = []
    for mult in multiples:
        budget = int(minimum_bytes * mult + 0.999999)  # ceil to whole bytes
        if budget in budgets:
            continue
        budgets.append(budget)
        for _ in range(reps):
            campaign.run(budget_bytes=budget, budget_x_min=mult, tag="swp")
    return budgets


# ------------------------------------------------------------------------
# CLI

def _cell_from_args(args) -> Cell:
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        raise SystemExit("no command given (expected after --)")
    return Cell(
        workload=args.workload, language=args.language, variant=args.variant,
        command=command, artifacts=args.artifact,
        expected_clean_sha256=args.expected_clean_sha256,
        adapter_quality=args.adapter_quality, timelimit_s=args.timelimit_s,
    )


def _campaign_from_args(args, cell) -> Campaign:
    with open(args.manifest) as fh:
        manifest = json.load(fh)
    box = BoxConfig.by_name(args.box)
    if manifest["box"] != box.name:
        raise SystemExit(
            f"manifest box {manifest['box']!r} != --box {box.name!r}")
    return Campaign(box=box, manifest=manifest, cell=cell,
                    out_path=args.out, sidecar_dir=args.sidecar_dir,
                    build_cmd=args.build_cmd)


def _add_cell_args(ap):
    ap.add_argument("--box", required=True, choices=["hatch", "j-slaa-us"])
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--workload", required=True)
    ap.add_argument("--language", required=True)
    ap.add_argument("--variant", default="rules-faithful",
                    choices=["rules-faithful", "idiomatic", "optimized"])
    ap.add_argument("--expected-clean-sha256")
    ap.add_argument("--adapter-quality", default="none",
                    choices=["exact", "estimate", "none"])
    ap.add_argument("--timelimit-s", type=int, default=300)
    ap.add_argument("--out", required=True)
    ap.add_argument("--sidecar-dir", required=True)
    ap.add_argument("--build-cmd",
                    help="unmeasured build step run once in the run dir")
    ap.add_argument("--artifact", action="append", default=[])
    ap.add_argument("command", nargs=argparse.REMAINDER)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="mode", required=True)

    p_search = sub.add_parser("search")
    _add_cell_args(p_search)
    p_search.add_argument("--default-budget", type=int, required=True)
    p_search.add_argument("--floor-bytes", type=int, default=8 * MIB)
    p_search.add_argument("--summary-out")

    p_sweep = sub.add_parser("sweep")
    _add_cell_args(p_sweep)
    p_sweep.add_argument("--minimum", type=int, required=True)
    p_sweep.add_argument("--reps", type=int, default=7)
    p_sweep.add_argument("--multiples",
                         help="comma list subset of 1.0,1.25,1.5,2,3,4,6 "
                              "(resume an interrupted sweep point-wise)")

    p_run = sub.add_parser("run")
    _add_cell_args(p_run)
    p_run.add_argument("--budget-bytes", type=int, required=True)
    p_run.add_argument("--minimum", type=int,
                       help="known minimum, to fill budget_x_min")
    p_run.add_argument("--reps", type=int, default=1)
    p_run.add_argument("--tag", default="run")

    args = ap.parse_args(argv)
    cell = _cell_from_args(args)
    try:
        with _campaign_from_args(args, cell) as campaign:
            if args.mode == "search":
                summary = search_minimum(
                    campaign, default_budget=args.default_budget,
                    floor_bytes=args.floor_bytes)
                print(json.dumps(summary, indent=1), file=sys.stderr)
                if args.summary_out:
                    with open(args.summary_out, "w") as fh:
                        json.dump(summary, fh, indent=1)
            elif args.mode == "sweep":
                multiples = SWEEP_MULTIPLES
                if args.multiples:
                    multiples = tuple(float(x)
                                      for x in args.multiples.split(","))
                sweep(campaign, minimum_bytes=args.minimum, reps=args.reps,
                      multiples=multiples)
            elif args.mode == "run":
                x_min = (args.budget_bytes / args.minimum
                         if args.minimum else None)
                if x_min is not None:
                    x_min = round(x_min, 4)
                for _ in range(args.reps):
                    campaign.run(budget_bytes=args.budget_bytes,
                                 budget_x_min=x_min, tag=args.tag)
    except (MeasurementUnavailable, SchemaError, RuntimeError) as exc:
        print(f"budget driver: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
