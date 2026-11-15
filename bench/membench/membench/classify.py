"""Termination classification for measured runs.

Kinds (plan section 6, Phase 1): ok, cgroup_oom, runtime_oom, timeout,
wasm_trap, error. The classification reads BenchExec's own verdict first
(terminationreason / returnvalue), then the measured peak against the
limit, then the program's output text. Order matters: a process the
cgroup killed is cgroup_oom even if its runtime also printed something.
"""

from __future__ import annotations

_RUNTIME_OOM_PATTERNS = (
    "OutOfMemoryError",
    "std::bad_alloc",
    "bad allocation",
    "Cannot allocate memory",
    "cannot allocate memory",
    "Out of memory: Killed process",  # host OOM killer, not cgroup: still runtime-side loss
)
_WASM_TRAP_PATTERNS = (
    "wasm trap",
    "RuntimeError: unreachable",
    "unreachable executed",
    "wasm 'unreachable'",
)


def classify(
    *,
    termination_reason: str | None,
    return_value: int | None,
    peak_bytes: int | None,
    memlimit_bytes: int | None,
    output_tail: str,
) -> str:
    reason = (termination_reason or "").strip().lower()
    if reason in ("memory", "memorylimit", "memlimit"):
        return "cgroup_oom"
    if reason in ("walltime", "cputime", "timeout", "timelimit"):
        return "timeout"
    if return_value == 0:
        return "ok"
    # BenchExec returnvalue is negative for signals; -9 / 137 both mean SIGKILL.
    killed = return_value in (-9, 137)
    if killed and memlimit_bytes and peak_bytes is not None:
        if peak_bytes >= 0.98 * memlimit_bytes:
            return "cgroup_oom"
    tail = output_tail or ""
    if any(p in tail for p in _WASM_TRAP_PATTERNS):
        return "wasm_trap"
    if any(p in tail for p in _RUNTIME_OOM_PATTERNS):
        return "runtime_oom"
    if killed and memlimit_bytes:
        # SIGKILL under a memory limit with no better explanation: the
        # cgroup OOM killer is the only mechanism that fits.
        return "cgroup_oom"
    return "error"
