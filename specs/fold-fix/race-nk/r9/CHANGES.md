# R9 — the change list (OPEN until wave 2 reports; frozen before the build starts, rule 22)

One build carries everything below. Its order (docs/procedure.md §3, a kernel input changed):
KERNEL_KEYSTREAM=1 kernel-rebuild (fresh dir) → wat2wasm → census ks_lowered → kernel-module-build runtime (K1) →
re-encode program_runtime (tools/reenc.sh) → mint the changed corpus files (serial) → records check → linkstream →
byform-link → byform-land → copy the nine files → the named tests.

| # | item | files | source | named tests |
|---|---|---|---|---|
| 1 | hash memo: a set root takes no digest-keyed memo | src/vs/kernel/wasm/program_runtime.vs ($hc_kind) | 68a42064c | test/vs/fin_u15_hash_test.vs; r8/pre/hs.vs + nil2.vs (S1 must differ) |
| 2 | the nil child stored eagerly under the defer flag | src/vs/kernel/wasm/eve.vs (slot_store) — KERNEL | this commit | test/vs/assoc_odd_args_test.vs; r8/pre/nil4.vs (A–H all true) |
| 3 | U4b — record-valued flat fold | (from flat-u4b) | pending | (its ledger) |
| 4 | U3 — eve on VS compiler fixes | (from flat-u3) | pending | (its ledger) |
| 5 | U4a — eve only (atom.broker), no VS build | — | pending | — |

Also re-run on the landed pair: r8-after.sh's set (vsfdiag twins, flatsem, U1's u1-after.sh), so R8's answers hold.
