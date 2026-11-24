# O4(C) on pair 7ef0932c706badf9 — the fix lands but does not move the measured shape (2026-11-05 ET)

MEASURED (probe.vs / probe3.vs / probe4.vs here; `bash scripts/vs-wasm-leg --cli run <probe>`), new pair vs main's d96a5aa51e72963b:

| probe                                               | new pair          | old pair          |
| --------------------------------------------------- | ----------------- | ----------------- |
| local-loop 100k, live-block delta                   | 8                 | 8                 |
| store-loop 100k into (make-array 1), delta in-form  | 100,004           | 100,004           |
| store-loop 1M, delta in-form                        | 1,000,004         | 1,000,004         |
| store-loop 100k, delta after the form ends (probe3) | 100,025           | 100,025           |
| (B)-hazard: shared box read back after 100k stores  | whole             | whole             |
| :epoch ring-slots before -> after 100k stores       | 4,227 -> 105,613  | 4,227 -> 105,613  |
| :allocator last field before -> after               | 24,859 -> 423,073 | 24,859 -> 423,073 |

Identical on both pairs, so arm (C) never runs on this shape. aset on a make-array lowers to rt-acc-set (core.vs
prog--aset--3 -> program_runtime.vs f1131) -> pstore with c = (acc_data b). The O4 handoff assumed that container is
uncounted and unlogged (tally_store answers 0). The identical counters say otherwise: tally_store takes its counted tail
(hold new, drop old, answer 1) and pstore releases old into the form's scope, which keeps it, and the 100k values stay
live past the form's end.

NEXT (static first, no rebuild): (1) read tl_counted / tl_is_logged for an acc's data block, and the K6 publish path,
to confirm which arm fires; (2) read where tally_release's scope entries are freed (when a form's scope closes, and
whether a top-level def's form closes one); (3) only then choose the producer fix: the scope release's lifetime for a
store into a frame-local array, under the operator's tally rule. aset_retention_test stays red (4 passed, 1 failed).
