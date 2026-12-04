# docs/examples/caps `vs run` "hang": re-derived at main be02501046, a correction

ds-lanes, 2026-11-30, 12:59–14:10 ET. Box clock ET. Logs: `hang-caps/` (a run directory, not kept in the tree).

**Names (2026-11-30 evening):** `VS_WORKERS` and `--workers` are gone. Integration a454d2f2ae and main refuse them (rc 2) and
name the replacements: `VS_MAX_THREADS=N` and `--max-threads N`. The runs below were measured with the old spelling, so
the log keeps it. To repeat run C, F or J today, use `VS_MAX_THREADS=1`.

## Verdict: not a hang. Banked as a correction.

My earlier note (R6 walkthrough 2) said the default multi-worker `vs run src/caps/main.vs` "did not finish in 10 min;
VS_WORKERS=1 works". Re-derived at main be02501046, that is wrong on both counts:

- With no 3-min cap, the default run **finishes**: 362 s, rc 3, the exact README output (run H).
- **VS_WORKERS=1 also fails the 3-min cap** while the caches are cold (runs C and F, rc 124).
- Once its run cache exists, the default run takes **0–1 s** (runs I1 and I2, at load 54), and VS_WORKERS=1 takes 108 s (run J).

**What decides it is whether the caches are warm, not how many workers run.** The pair relink in be02501046 left every
compile cache cold. A cold `vs run` compiles the program and its requires (vs.host.roots, clojure.string) inside a single
compiler wasmtime: run G sampled that one process still running at t=170 s. Each capped run was killed before it wrote its
cache entry, so the next run started cold again, and that looks like a hang. `vs compile -o` warms a different cache
key: after run D, runs E1 and E2 were still cold. The run cache is keyed by the tree's realpath and the program
(scripts/mesh-fast), so a fresh clone at a new path always starts cold.

Provenance: tree = release/r6-examples e03865bcd5 with main be02501046 merged (runs A–H; the merge was in progress and its
VS sources equal main's), then 3e3a07bd0c (runs I1, I2, J). The native front (src/engine/aot/out/vs) was not
built, so every run went through bin/vs → scripts/vs-wasm-leg. Each run: `cd docs/examples/caps && nice timeout 180 ../../bin/vs run
src/caps/main.vs` (H used timeout 900 for diagnosis only). The load figure is the 1-minute load average at the start
(8 CPUs).

| run | start ET | load     | mode                          | cache                                          | rc    | wall      |
| --- | -------- | -------- | ----------------------------- | ---------------------------------------------- | ----- | --------- |
| A   | 12:59:37 | 18       | default                       | cold (post-relink)                             | 124   | 180 s     |
| B   | 13:02:43 | 20 → 167 | default                       | cold                                           | 124   | 183 s     |
| C   | 13:07:25 | 157      | VS_WORKERS=1                  | cold                                           | 124   | 183 s     |
| D   | 13:11:25 | 89       | `vs compile -o` (README step) | cold                                           | 0     | 410 s     |
| E1  | 13:18:24 | 15       | default                       | run cache cold                                 | 124   | 180 s     |
| E2  | 13:21:24 | 15       | default                       | run cache cold                                 | 124   | 180 s     |
| F   | 13:24:28 | 11       | VS_WORKERS=1                  | cold                                           | 124   | 180 s     |
| G   | 13:28:04 | 18       | default, sampled              | cold; one compiler wasmtime running at t=170 s | 124   | 180 s     |
| H   | 13:31:08 | 20       | default, 900 s diagnostic cap | cold                                           | **3** | **362 s** |
| I1  | 14:08:08 | 54       | default                       | warm (run cache from H)                        | **3** | **1 s**   |
| I2  | 14:08:09 | 54       | default                       | warm                                           | **3** | **0 s**   |
| J   | 14:08:15 | 51       | VS_WORKERS=1                  | compile cache partly warm                      | **3** | **108 s** |

## What stays and what follows

- **The README stays on `vs compile` + `wasmtime run`.** No code was fixed, so the condition for switching to `vs run`
  ("once fixed") is not met. `vs run` adds a second cold compile with its own cache key. It is correct (rc 3, exact output)
  but takes about 6 min cold.
- **Open, for the fresh-machine gate:** on a truly cold machine right after a relink, even the README's compile step took
  410 s (run D), past the ~3-min cap per step. The box walkthroughs passed because the shared compile caches were warm. The
  cap is not raised. Owner: the compiler/toolchain seat (cold compile time after a relink). Discriminator for anyone who
  re-runs this: warm or cold `~/.cache/vs` (compile and mesh-run) for this tree path; the worker count does not matter.
