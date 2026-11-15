"""JSONL record schema (plan section 4.4) and its validator.

One JSON object per measured run. Every number in the final report must
trace to a record that passes validate_record(). Fields that a given box
or adapter cannot produce are null, never omitted and never fabricated:
on a box without a cgroup memory controller no record can be produced
at all (the executor refuses), and adapter_quality says how much the
Layer B numbers in a record may be trusted.
"""

from __future__ import annotations

from . import SCHEMA_VERSION

VARIANTS = ("rules-faithful", "idiomatic", "optimized")
TERMINATIONS = ("ok", "cgroup_oom", "runtime_oom", "timeout", "wasm_trap", "error")
ADAPTER_QUALITIES = ("exact", "estimate", "none")

_HEX64 = 64


class SchemaError(ValueError):
    pass


def _is_int(x) -> bool:
    return isinstance(x, int) and not isinstance(x, bool)


def _is_num(x) -> bool:
    return (isinstance(x, (int, float)) and not isinstance(x, bool))


def validate_record(rec: dict) -> None:
    """Raise SchemaError on the first violation found."""
    if not isinstance(rec, dict):
        raise SchemaError("record is not an object")

    def need(key):
        if key not in rec:
            raise SchemaError(f"missing field: {key}")
        return rec[key]

    if need("schema_version") != SCHEMA_VERSION:
        raise SchemaError(f"schema_version must be {SCHEMA_VERSION}")
    for key in ("run_id", "recorded_at_utc", "box", "workload", "language", "cwd"):
        if not isinstance(need(key), str) or not rec[key]:
            raise SchemaError(f"{key} must be a non-empty string")
    sha = need("env_manifest_sha256")
    if not (isinstance(sha, str) and len(sha) == _HEX64):
        raise SchemaError("env_manifest_sha256 must be a 64-char hex string")
    if need("variant") not in VARIANTS:
        raise SchemaError(f"variant must be one of {VARIANTS}")
    budget = need("budget_bytes")
    if budget is not None and not (_is_int(budget) and budget > 0):
        raise SchemaError("budget_bytes must be a positive int or null")
    x_min = need("budget_x_min")
    if x_min is not None and not (_is_num(x_min) and x_min > 0):
        raise SchemaError("budget_x_min must be a positive number or null")
    cmd = need("command")
    if not (isinstance(cmd, list) and cmd and all(isinstance(c, str) for c in cmd)):
        raise SchemaError("command must be a non-empty list of strings")

    phases = need("phases")
    if not isinstance(phases, dict):
        raise SchemaError("phases must be an object")
    for name, dur in phases.items():
        if dur is not None and not (_is_num(dur) and dur >= 0):
            raise SchemaError(f"phases[{name!r}] must be a non-negative number or null")

    la = need("layer_a")
    if not isinstance(la, dict):
        raise SchemaError("layer_a must be an object")
    for key in ("peak_bytes", "minor_faults", "major_faults", "exit_code"):
        v = la.get(key, "MISSING")
        if v == "MISSING":
            raise SchemaError(f"layer_a missing field: {key}")
        if v is not None and not _is_int(v):
            raise SchemaError(f"layer_a.{key} must be an int or null")
    if not _is_num(la.get("wall_s")) or la["wall_s"] < 0:
        raise SchemaError("layer_a.wall_s must be a non-negative number")
    if la.get("cpu_s") is not None and not (_is_num(la["cpu_s"]) and la["cpu_s"] >= 0):
        raise SchemaError("layer_a.cpu_s must be a non-negative number or null")
    if la.get("termination") not in TERMINATIONS:
        raise SchemaError(f"layer_a.termination must be one of {TERMINATIONS}")
    if la.get("peak_bytes") is None and la.get("termination") == "ok":
        raise SchemaError("a successful record must carry a measured peak_bytes")

    lb = need("layer_b")
    if not isinstance(lb, dict):
        raise SchemaError("layer_b must be an object")
    for key in ("bytes_allocated", "allocations", "live_after_settle_bytes"):
        v = lb.get(key, "MISSING")
        if v == "MISSING":
            raise SchemaError(f"layer_b missing field: {key}")
        if v is not None and not (_is_int(v) and v >= 0):
            raise SchemaError(f"layer_b.{key} must be a non-negative int or null")

    if need("adapter_quality") not in ADAPTER_QUALITIES:
        raise SchemaError(f"adapter_quality must be one of {ADAPTER_QUALITIES}")

    arts = need("artifacts")
    if not isinstance(arts, list):
        raise SchemaError("artifacts must be a list")
    for art in arts:
        if not isinstance(art, dict) or not isinstance(art.get("path"), str):
            raise SchemaError("each artifact needs a path string")
        blob = art.get("git_blob_sha")
        if not (isinstance(blob, str) and len(blob) == 40):
            raise SchemaError("each artifact needs a 40-char git blob sha")

    out_sha = need("output_sha256")
    if not (isinstance(out_sha, str) and len(out_sha) == _HEX64):
        raise SchemaError("output_sha256 must be a 64-char hex string")
