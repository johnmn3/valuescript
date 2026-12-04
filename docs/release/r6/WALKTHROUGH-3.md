# R6 walkthrough 3: release/r6-examples with main be02501046 merged (box, 2026-11-30 ET)

Tree: release/r6-examples 3edf2bca89 (merge 3e3a07bd0c of main = integration be02501046: PAR ordered steps and the pair
relink). Tools compiled from this tree (`VS_ENGINE=wasmtime bin/vs compile toolchain/<t>.vs`): records 115 s,
build-starlark 241 s, build-gen 34 s, check-build-gen-fresh 173 s, check-examples 511 s. vs-aot and vs-load were built
with build.c's cc flags. The checker command was `nice vs-aot --host --inherit-env --dir /::/ check-examples.wasm <tree>
docs/examples/hello docs/examples/lib docs/examples/caps`, with each step under `timeout 180`.

| check                                                              | result                                                                                        |
| ------------------------------------------------------------------ | --------------------------------------------------------------------------------------------- |
| check-build-gen-fresh                                              | PASS x2 (both halves; gen.manifest regenerated after the merge)                               |
| records check                                                      | definitions 18747 · stale 0 · doubled 0 (rc 0, 373 s)                                         |
| check-examples run 1, 14:10–14:23 ET, caches cold after the relink | **2/3: docs/examples/hello step `vs run src/hello/core.vs` FAIL (180 s, exit 124)**; lib 6/6, caps 13/13 |
| check-examples run 2, 14:24–14:25 ET, load 28 → 19                 | **3/3 PASS** (hello 4/4, lib 6/6, caps 13/13); 77 s total, slowest step 20 s                  |

Run 1's failure is the cold-cache effect re-derived in [HANG-CAPS-VS-RUN.md](HANG-CAPS-VS-RUN.md). The relink left every
compile cache cold, and a cold `vs run` of hello took longer than the 3-min cap. The cap is not raised. **This is open for
the fresh-machine gate:** a machine with no ~/.cache/vs, or any machine right after a relink, can hit it on the first step.
Owner: the compiler/toolchain seat (cold compile time). Logs: `walkthrough-3/` (a run directory, not kept in the tree).

## Run 3: integration 6aff6fd6b5 merged (a7250dda8b), 14:34–14:35 ET, load 18 → 16

check-build-gen-fresh PASS x2 (build-gen 550, build-starlark 55). The records tree b244186346 is the same as at be02501046
(records 18747 · stale 0 · doubled 0 stands). check-examples **3/3 PASS** (hello 4/4, lib 6/6, caps 13/13), 79 s. Log:
`walkthrough-3/run3-on-6aff6fd6b5.log`.
