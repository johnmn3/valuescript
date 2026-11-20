# R9 — the change list — FROZEN 2026-11-17 11:10 AM ET (rule 22: nothing joins once the build starts)

One build carries everything below. Its order (docs/procedure.md §3, a kernel input changed):
KERNEL_KEYSTREAM=1 kernel-rebuild (fresh dir) → wat2wasm → census ks_lowered → kernel-module-build runtime (K1) →
re-encode program_runtime (tools/reenc.sh) → mint the changed corpus files (serial) → records check → linkstream →
byform-link → byform-land → copy the nine files → the named tests.

| # | item | files | source | named tests |
|---|---|---|---|---|
| 1 | hash memo: a set root takes no digest-keyed memo | src/vs/kernel/wasm/program_runtime.vs ($hc_kind) | 68a42064c | test/vs/fin_u15_hash_test.vs; r8/pre/hs.vs + nil2.vs (S1 must differ) |
| 2 | the nil child stored eagerly under the defer flag | src/vs/kernel/wasm/eve.vs (slot_store) — KERNEL | this commit | test/vs/assoc_odd_args_test.vs; r8/pre/nil4.vs (A–H all true) |
| 3 | U4b — record-valued flat fold (ROW plan for (->T …), typed chunk, record rows, field read = load) | src/vs/analyzer.vs, src/vs/core.vs (no program_runtime, no kernel) | merge 80279cd6e; forms posted LOG 10:12 AM ET (coop rule 2) | flat/u4b/u4b-after.sh (traced compiles; vanilla_record vs vanilla_stream; flatsem-rec twins vs R8's; vector flatsem vs R6's; 5 fold + 20 record test files) |
| 4 | U3 — eve on VS: (a) the image's bare seq/rest/next/cons are the program core's (vs-seq/vs-rest/vs-next/vs-cons); (b) ses-load-now? loads a form whose analysis registered a user macro (ses-mx-registered?) | src/vs/core.vs, src/vs/analyzer.vs; scripts/vs-wasm-leg (VS_SESSION_KEEP, tooling); .unresolved-callees: 4 lines STALE at the land (am-seq-arm, js-array-seq-arm, seq-chain, js/Array.from) — settled after the land | merge 3a347f8d4 | a dev image (redef) of R9's records + flat1.vs in THE SESSION: E rows and how far eve's prelude loads (expected to stop at (b')) |
| 5 | U4a — eve only (atom.broker), no VS build | — | collated 3d0dd2c232 + 59217afaca; in release/eve-0.9.3.2 | — |

Also re-run on the landed pair: r8-after.sh's set (vsfdiag twins, flatsem, U1's u1-after.sh), so R8's answers hold.

NOT in R9 (named): (b') — THE SESSION's multi-arity fn with a variadic arity (every `[& args]` user macro: argc 3 traps
in a loaded record's invoke.d3, argc 4+ answers the stamp arm). Producer unconfirmed (U3: program_runtime C2 split /
boot.vs loaded-record resolution, read not measured); a fix not yet written cannot join a frozen build (rule 22), and
R9 is the act that makes (a) / (b) measurable end to end on the compile route. (b') is the next unit, measured on R9's
dev image.
