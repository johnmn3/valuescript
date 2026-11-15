import copy
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from membench.schema import SchemaError, validate_record  # noqa: E402


def valid_record():
    return {
        "schema_version": 1,
        "run_id": "binary-trees-c-abcd1234-00",
        "recorded_at_utc": "2026-10-25T05:00:00+00:00",
        "box": "j-slaa-us",
        "env_manifest_sha256": "a" * 64,
        "workload": "binary-trees",
        "language": "c",
        "variant": "rules-faithful",
        "budget_bytes": 1073741824,
        "budget_x_min": None,
        "command": ["./binarytrees", "21"],
        "cwd": "/home/john/membench-stage/x",
        "phases": {},
        "layer_a": {
            "peak_bytes": 280_000_000, "wall_s": 2.5, "cpu_s": 2.4,
            "minor_faults": None, "major_faults": None,
            "exit_code": 0, "termination": "ok",
        },
        "layer_b": {"bytes_allocated": None, "allocations": None,
                    "live_after_settle_bytes": None},
        "adapter_quality": "none",
        "artifacts": [{"path": "fixtures/binarytrees",
                       "git_blob_sha": "b" * 40}],
        "output_sha256": "c" * 64,
    }


class TestSchema(unittest.TestCase):
    def test_valid_record_passes(self):
        validate_record(valid_record())

    def test_missing_field_rejected(self):
        rec = valid_record()
        del rec["workload"]
        with self.assertRaises(SchemaError):
            validate_record(rec)

    def test_bad_variant_rejected(self):
        rec = valid_record()
        rec["variant"] = "tuned-to-death"
        with self.assertRaises(SchemaError):
            validate_record(rec)

    def test_bad_termination_rejected(self):
        rec = valid_record()
        rec["layer_a"]["termination"] = "fine"
        with self.assertRaises(SchemaError):
            validate_record(rec)

    def test_ok_record_without_peak_rejected(self):
        rec = valid_record()
        rec["layer_a"]["peak_bytes"] = None
        with self.assertRaises(SchemaError):
            validate_record(rec)

    def test_failed_record_may_lack_peak(self):
        rec = valid_record()
        rec["layer_a"]["peak_bytes"] = None
        rec["layer_a"]["termination"] = "cgroup_oom"
        rec["layer_a"]["exit_code"] = -9
        validate_record(rec)

    def test_bad_blob_sha_rejected(self):
        rec = copy.deepcopy(valid_record())
        rec["artifacts"][0]["git_blob_sha"] = "short"
        with self.assertRaises(SchemaError):
            validate_record(rec)


if __name__ == "__main__":
    unittest.main()
