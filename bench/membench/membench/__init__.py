"""membench — VS memory-profile measurement harness (plan Phases 0+1).

Layer A only in this lane: BenchExec/cgroup OS-level truth (peak bytes from
the cgroup peak register via BenchExec, wall/CPU time), a Sightglass-style
marker protocol for phase separation, and the JSONL record schema of
plan section 4.4. Layer B adapters are Lane B; workload ports are Lane C.
"""

__version__ = "0.1.0"
SCHEMA_VERSION = 1
