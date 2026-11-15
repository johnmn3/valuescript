"""Sightglass-style start/stop marker protocol.

A measured program delimits its phases by printing lines of the form

    MEMBENCH <phase> START <monotonic_ns>
    MEMBENCH <phase> STOP  <monotonic_ns>

to stdout, where <monotonic_ns> is the program's own CLOCK_MONOTONIC
reading in nanoseconds. The runner strips marker lines from the program's
stdout and turns each START/STOP pair into a phase duration, so compile /
instantiate / execute time are never conflated (plan section 4.1).
A marker without a timestamp is tolerated but yields duration None.
"""

from __future__ import annotations

import re

_MARKER_RE = re.compile(r"^MEMBENCH ([A-Za-z0-9_.-]+) (START|STOP)(?: (\d+))?\s*$")


class MarkerError(ValueError):
    """Raised when marker lines are malformed or unpaired."""


def parse_markers(stdout_text: str):
    """Split stdout into (phases, clean_stdout).

    phases: {phase_name: {"start_ns": int|None, "stop_ns": int|None,
                          "duration_s": float|None}}
    Repeated phases accumulate duration. Unpaired markers raise MarkerError.
    """
    phases: dict[str, dict] = {}
    open_starts: dict[str, int | None] = {}
    clean_lines: list[str] = []
    for line in stdout_text.splitlines():
        m = _MARKER_RE.match(line)
        if not m:
            clean_lines.append(line)
            continue
        phase, kind, ns = m.group(1), m.group(2), m.group(3)
        ns_val = int(ns) if ns is not None else None
        entry = phases.setdefault(
            phase, {"start_ns": None, "stop_ns": None, "duration_s": None}
        )
        if kind == "START":
            if phase in open_starts:
                raise MarkerError(f"duplicate START for phase {phase!r}")
            open_starts[phase] = ns_val
            if entry["start_ns"] is None:
                entry["start_ns"] = ns_val
        else:  # STOP
            if phase not in open_starts:
                raise MarkerError(f"STOP without START for phase {phase!r}")
            start_ns = open_starts.pop(phase)
            entry["stop_ns"] = ns_val
            if start_ns is not None and ns_val is not None:
                dur = (ns_val - start_ns) / 1e9
                entry["duration_s"] = (entry["duration_s"] or 0.0) + dur
    if open_starts:
        raise MarkerError(f"START without STOP for phases: {sorted(open_starts)}")
    return phases, "\n".join(clean_lines)


def phase_durations(phases: dict) -> dict[str, float | None]:
    """Flatten parse_markers output to {phase: duration_s|None} for records."""
    return {name: entry["duration_s"] for name, entry in phases.items()}
