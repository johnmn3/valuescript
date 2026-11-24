# membench — VS memory-profile measurement harness (Lane A: Phases 0+1)

Plan of record: `~/workspace/vs-memory-profile-impl-plan-2026-10-25.md`.
This package is Layer A of that plan: identical OS-level measurement for
every language, via BenchExec/cgroups. Layer B adapters are Lane B;
workload ports are Lane C. Nothing in here measures VS yet.

## The one rule that shapes everything

Peak memory comes **only** from the cgroup peak register, read by
BenchExec. Never from `wait4`/`getrusage` (a child's rusage peak
inherits its parent's memory at launch — a heavy harness process would
inflate every cell), and never from `/proc` sampling (kostya's method;
misses spikes and is not a peak). If a box cannot produce a cgroup
measurement, the executor refuses and says why. There is no fallback
number.

## Boxes (measured Phase 0, 2026-10-25 — see `data/`)

| box       | role                                                             | cgroup state                                                                                                               | BenchExec invocation                                                                       |
| --------- | ---------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| hatch     | pilot                                                            | v2 hierarchy, **zero delegated controllers** (`cgroup.controllers` is empty; no `memory.peak` exists) → **cannot measure** | —                                                                                          |
| j-slaa-us | full-matrix target (4 cores, 16 GB; disk 99% full — stage small) | v2, full controller set incl. `memory`                                                                                     | `systemd-run --user --scope --slice=benchexec -p Delegate=yes -- runexec --no-container …` |

On j-slaa-us both parts of the prefix are load-bearing: the delegated
systemd scope is what lets BenchExec create sub-cgroups, and
`--no-container` sidesteps Ubuntu 24.04's restriction on unprivileged
user namespaces (cgroup accounting does not need the container).
BenchExec 3.35 is installed on hatch via pip and on the server via
`python3 -m pip install --user --break-system-packages benchexec`
(`setup.sh` reproduces both, idempotently).

## Layout

- `membench/env_manifest.py` — environment freeze. `--collect-only`
  prints this box's manifest; `--ssh john@j.slaa.us --name j-slaa-us
  --out FILE` collects the server's by shipping this file over ssh.
  `manifest_sha256` (over the stable fields, timestamp excluded)
  stamps every record.
- `membench/executor.py` — BenchExec wrapper + box configs + staging
  for ssh boxes. Local runs and ssh runs share the code path after
  launch; ssh runs stage artifacts into `~/membench-stage/<run>/` on
  the server, run there, and pull the measured output back.
- `membench/markers.py` — the marker protocol: measured programs print
  `MEMBENCH <phase> START|STOP <monotonic_ns>`; phases (compile /
  instantiate / execute) are reported separately, always.
- `membench/schema.py` — the JSONL record schema (plan §4.4), with
  `adapter_quality` and per-artifact git blob identity. Records are
  validated before they are appended; a successful record must carry
  a measured peak.
  Collation amendment (2026-10-25, coordinator): a cross-validated
  adapter — one carrying two independent witnesses by design, today
  the Java JMH+JFR adapter — records per-witness allocation fields
  (`alloc_bytes_per_op_<witness>`) plus the witnesses' agreement in
  its conformance block, instead of a single `alloc_bytes`. That is
  the record telling the truth about having two figures; the §4.4
  null-never-omitted discipline applies to each witness field.
- `membench/classify.py` — termination classification: `ok`,
  `cgroup_oom`, `runtime_oom`, `timeout`, `wasm_trap`, `error`.
- `membench/runner.py` — CLI that runs a cell for N reps and appends
  validated records.
- `membench/tables.py` — JSONL → median ± MAD markdown table.
- `fixtures/` — `alloc_touch.py` (known allocator for the smokes),
  `phases_fixture.py` (phase-separation fixture), `binarytrees.c`
  (the Phase 1 gate fixture; spec algorithm, one malloc per node,
  **no pool** — Lane C owns the real port set).
- `smokes/run_smokes.py` — Phase 0 smokes; **run it on the box under
  test**. (a) 100 MiB allocator under a 150 MB cap → plausible peak;
  (b) inherited-peak regression (parent holds 300 MiB, child peak
  must stay < 32 MiB); (c) 1 GiB allocation under a 128 MB cap →
  classified `cgroup_oom`. Writes a `.txt` evidence log + JSON summary.
- `tests/` — unit tests (`python3 -m unittest discover -s tests`).
  The inherited-peak integration test skips, with the diagnosis as
  its reason, on a box that cannot measure.
- `data/` — committed evidence: both boxes' manifests, both boxes'
  smoke results, the gate cell's JSONL + derived table.

## Running the gate cell (as executed in Phase 1)

```sh
gcc -O2 -o fixtures/binarytrees fixtures/binarytrees.c
python3 -m membench.runner --box j-slaa-us \
  --manifest data/environment-manifest-j-slaa-us.json \
  --workload binary-trees --language c --variant rules-faithful \
  --budget-bytes 1073741824 --timelimit-s 120 --reps 5 \
  --out data/gate-binarytrees-c.jsonl \
  --artifact fixtures/binarytrees -- ./binarytrees 21
python3 -m membench.tables data/gate-binarytrees-c.jsonl \
  --out data/gate-binarytrees-c-table.md
```

Stated variance bar for the gate: identical `output_sha256` on all
5 reps, all `termination=ok`, peak MAD ≤ 5% of peak median. Wall time
is reported but not barred — it moves with box load; peak is the
memory number and is deterministic for this workload.
