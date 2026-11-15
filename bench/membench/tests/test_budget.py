"""Unit tests for membench.budget (Layer C driver) with a fake executor.

The fake passes a run iff budget >= THRESHOLD, so the binary search's
convergence, confirmation, record shape and sidecar writing are all
exercised without a measuring box.
"""

import hashlib
import json
import os
import tempfile
import unittest

from membench.budget import (Campaign, Cell, clean_sha256, parse_mblb,
                             search_minimum, sweep)
from membench.executor import BoxConfig, _memlimit_arg
from membench.schema import validate_record

MIB = 1024 * 1024
THRESHOLD = 200 * MIB
GOOD_STDOUT = "result 42\n"
GOOD_SHA = hashlib.sha256(GOOD_STDOUT.encode()).hexdigest()


class FakeExecutor:
    def __init__(self):
        self.runs = []

    def require_capable(self):
        return None

    def execute(self, command, *, memlimit_bytes, timelimit_s, cwd=None,
                run_id=None):
        self.runs.append((run_id, memlimit_bytes))
        if memlimit_bytes >= THRESHOLD:
            return {"return_value": 0, "wall_s": 1.5, "cpu_s": 1.4,
                    "peak_bytes": THRESHOLD - MIB,
                    "termination_reason": None, "termination": "ok",
                    "stdout_text": GOOD_STDOUT, "raw_log": ""}
        return {"return_value": 137, "wall_s": 0.2, "cpu_s": 0.1,
                "peak_bytes": memlimit_bytes,
                "termination_reason": "memory", "termination": "cgroup_oom",
                "stdout_text": "", "raw_log": ""}


def make_campaign(tmp):
    cell = Cell(workload="binary-trees", language="c",
                variant="rules-faithful", command=["./binarytrees", "21"],
                artifacts=[], expected_clean_sha256=GOOD_SHA,
                adapter_quality="none", timelimit_s=60)
    manifest = {"box": "hatch", "manifest_sha256": "a" * 64}
    return Campaign(box=BoxConfig.hatch(), manifest=manifest, cell=cell,
                    out_path=os.path.join(tmp, "cell.jsonl"),
                    sidecar_dir=os.path.join(tmp, "sidecars"),
                    session_prefix="test0001", executor=FakeExecutor())


class TestMemlimitArg(unittest.TestCase):
    def test_always_exact_bytes(self):
        # BenchExec reads "MB" decimally; the enforced cap must equal
        # the recorded budget_bytes at every value, MiB multiples
        # included (pilot finding, membench-pilot STATUS).
        for n in (8 * MIB, 200 * MIB, 283115520, 12345):
            self.assertEqual(_memlimit_arg(n), f"{n}B")


class TestHelpers(unittest.TestCase):
    def test_clean_sha_ignores_harness_lines(self):
        text = "MEMBENCH execute START 1\nMBLB bytes_allocated=5\nresult 42\n"
        self.assertEqual(clean_sha256(text), GOOD_SHA)

    def test_clean_sha_strips_benchexec_header(self):
        body = "result 42\n"
        raw = "./binarytrees 21\n\n\n" + "-" * 80 + "\n\n\n" + body
        self.assertEqual(clean_sha256(raw), GOOD_SHA)

    def test_parse_mblb(self):
        out = parse_mblb("x\nMBLB bytes_allocated=100 allocations=7 "
                         "live_after_settle_bytes=3\n")
        self.assertEqual(out, {"bytes_allocated": 100, "allocations": 7,
                               "live_after_settle_bytes": 3})
        self.assertEqual(parse_mblb("nothing\n")["bytes_allocated"], None)


class TestResultVerdict(unittest.TestCase):
    def test_record_persists_result_verdict(self):
        with tempfile.TemporaryDirectory() as tmp:
            camp = make_campaign(tmp)
            with camp:
                rec, _res = camp.run(budget_bytes=THRESHOLD,
                                     budget_x_min=None, tag="nom")
            self.assertEqual(rec["result"],
                             {"ok": True, "clean_sha256": GOOD_SHA})
            validate_record(rec)

    def test_wrong_output_terminating_ok_is_not_a_pass(self):
        class LyingExecutor(FakeExecutor):
            def execute(self, command, **kw):
                out = super().execute(command, **kw)
                if out["termination"] == "ok":
                    out = dict(out, stdout_text="result 43\n")
                return out

        with tempfile.TemporaryDirectory() as tmp:
            camp = make_campaign(tmp)
            camp.executor = LyingExecutor()
            with camp:
                rec, _res = camp.run(budget_bytes=THRESHOLD,
                                     budget_x_min=None, tag="nom")
            self.assertEqual(rec["layer_a"]["termination"], "ok")
            self.assertFalse(rec["result"]["ok"])


class TestSearch(unittest.TestCase):
    def test_converges_and_confirms(self):
        with tempfile.TemporaryDirectory() as tmp:
            camp = make_campaign(tmp)
            with camp:
                summary = search_minimum(camp, default_budget=1024 * MIB,
                                         floor_bytes=8 * MIB)
            self.assertEqual(summary["minimum_bytes"], THRESHOLD)
            self.assertEqual(summary["largest_failing_bytes"],
                             THRESHOLD - MIB)
            with open(camp.out_path) as fh:
                recs = [json.loads(ln) for ln in fh if ln.strip()]
            self.assertTrue(recs)
            for rec in recs:
                validate_record(rec)
            sidecars = os.listdir(camp.sidecar_dir)
            self.assertEqual(len(sidecars), len(recs))

    def test_default_failure_stops(self):
        with tempfile.TemporaryDirectory() as tmp:
            camp = make_campaign(tmp)
            camp.cell.expected_clean_sha256 = "0" * 64
            with camp:
                with self.assertRaises(RuntimeError):
                    search_minimum(camp, default_budget=1024 * MIB,
                                   floor_bytes=8 * MIB)


class TestSweep(unittest.TestCase):
    def test_budgets_and_x_min(self):
        with tempfile.TemporaryDirectory() as tmp:
            camp = make_campaign(tmp)
            with camp:
                budgets = sweep(camp, minimum_bytes=100 * MIB, reps=2)
            self.assertEqual(budgets, [100 * MIB, 125 * MIB, 150 * MIB,
                                       200 * MIB, 300 * MIB, 400 * MIB,
                                       600 * MIB])
            with open(camp.out_path) as fh:
                recs = [json.loads(ln) for ln in fh if ln.strip()]
            self.assertEqual(len(recs), 14)
            self.assertEqual({r["budget_x_min"] for r in recs},
                             {1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 6.0})
            for rec in recs:
                validate_record(rec)


if __name__ == "__main__":
    unittest.main()
