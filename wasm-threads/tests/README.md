# Threads subsystem tests — the mesh leg

`run.py` is the harness for every program under `progs/`: L05 threads-workers (C1–C17,
the L05 plan), and the mesh halves of L03 (a1–a13), L04 (l04-*), L07
(l07-*) and L13 (l13-*, registered by `async_futures.py`). The hostless halves are `.vs` files under
`vs/test-xfail/<area>/` (`vs test`).

## The pipeline and the two mesh hosts

```
vs compile progs/<p>.vs -o <p>.wasm                      # + <p>.names
python3 vs/wasm-threads/transform.py <p>.wasm <p>.names <p>.threads.wasm   # + .tcb.json sidecar
<host> <p>.threads.wasm --workers N [-- args...]
```

Hosts (2026-10-12: "We have a wasmtime host. And we have a node host. For node, we can use JS. For
wastime, we don't want to pay the rust build/confusion cost."):

- `--host wasmtime` (default): `python3 vs/term/hosts/wasmtime/vs-mesh` — the published `wasmtime` package
  (`pip install wasmtime==45.0.0`, `vs/scripts/ensure-wasm-toolchain`), no Rust;
- `--host node`: `node vs/wasm-threads/mesh.mjs`.

A test passes only when it passes on both: run the suite once per host. `vs run [--workers N] <file.vs>` runs the same
pipeline from the CLI on the native embedder: every `vs` run is multi-threaded, and there is no mesh verb.

## Running

```bash
python3 vs/wasm-threads/tests/run.py --self-test [--host node]     # C2: the verdict logic on five synthetic programs
                                                                   # + C17's on canned runs (no host needed)
python3 vs/wasm-threads/tests/run.py --host wasmtime --no-perf     # every correctness row
python3 vs/wasm-threads/tests/run.py --host node --no-perf
python3 vs/wasm-threads/tests/run.py --only l05-c8 --workdir /tmp/t   # a subset; --workdir keeps (and reuses) artifacts
python3 vs/wasm-threads/tests/run.py --category P                  # the perf rows (median of 3; judged only below --max-load)
```

`VALUESCRIPT_PATH=<builder.wasm>` runs the suite against another builder (a scratch gen-1, a landing).

`kernel_bindings.py` (row `l05-c7-kernel-direct`, also runnable alone: `python3 vs/wasm-threads/tests/kernel_bindings.py
[--kernel K] [--vars V] [--threads N] [--iters N]`) is C7 one layer below the mesh and needs no builder: the committed
`kernel.wasm` (bnd.vs, the per-thread binding stack) and `vars.wat` assembled with wabt, one instance pair per thread over
one shared memory, real OS threads. It prints `KERNEL-BINDINGS: n/m PASS`. Against the vars module of 0fcd7ef8c^ (the
shallow binding: the var table's readers never asked the thread's frames) it reads 8/19 -- the negative control.

## Verdicts (C2)

`PASS`, `XFAIL` (fails, and the row expects it: the row names the other work whose producer the builder lacks) are as
expected. `FAIL`, `XPASS`, `CRASH` (a trap or host failure: `vs-mesh: crash:` on stderr, rc 134, a signal — never an
expected failure), `TIMEOUT` and `INVALID` (could not set up, or refused to judge: a timing row on a loaded box, or a
builder that lacks what the row `needs`) are unexpected and make the run exit 1.

`needs` (run.py): `core-hooks` — the builder's core.vs calls its mesh hooks (read from the transform's log: its
"warning: inlined mesh hooks" naming a vs.core future hook means a mesh deref cannot reach the mesh; outside the harness
the transform refuses such a program, FATAL, unless `VS_MESH_ALLOW_INLINED_HOOKS=1`); `setters` — the program link
exports all four thread-id setters as real functions (the sidecar's `setters`); `par-hooks` — the builder's core.vs
CALLS the auto-parallel engine's spawn (`prog-h-future-spawn` / `-join` / `worker?`): the transform's log shows neither an
inlined-hooks warning naming one of them nor "rewired vs.core/prog-h-future-spawn ... note: no call site", else pmap's
chunks cannot reach a worker (the `l05-mf3-pmap-*` rows). The source half of the hook order is
the static gate `vs/scripts/check-mesh-hooks` (gate-battery).

## The scaling row (C17, `l05-c17-brc-scaling`, category P)

`vs/bench/1brc/bench_parallel_wasm.vs` over 500,000 generated rows (`random.Random(42)`), medians of 3 runs each of
serial / 1 / 2 / 4 workers. Wall AND the CPU critical path (main's CPU + the slowest worker's, from the `VS_MESH_STATS`
line both hosts print at exit) are judged against `C17_LIMITS`: 1 worker <= 1.30x serial (C1's perf leg), 2 workers <=
0.70x, 4 workers <= 0.45x. The serial reference is per host: `wasmtime run ... --dir /`, or on the Node host
`node vs/wasm-threads/mesh.mjs <untransformed module> --serial` (one worker_thread under node:wasi; platform calls only,
no mesh protocol). A wrong answer, a non-zero exit or a RUN-TRIP is FAIL on any box, judged before the load; a threshold
shortfall on a box whose 1-minute load exceeds `--max-load` is INVALID, and its Result keeps every number (the summary's
perf block). The verdict logic is pinned by `--self-test` on canned runs (`C17_SELF_TESTS`): a clean quiet run PASS, one
worker at 5.00x FAIL, a wrong answer FAIL on a quiet and on a loaded box, a clean loaded run INVALID with numbers kept.
