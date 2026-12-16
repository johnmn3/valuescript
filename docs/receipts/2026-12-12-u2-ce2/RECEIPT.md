# U2 · compile-only checks after the F2 fix and the step 6 twins (2026-12-12, ET)

Tree c6a2fc0bbe (worktree), pair 95a011effe3a3f6b, under flock /workspace/bigjob.lock, 1:41-1:44 AM ET. No harvest, no link.

| check | result | before |
| --- | --- | --- |
| corpus-emit wasm/backend.vs | 298/316, 48 s | 298/316 (tree 1177260e56) |
| corpus-emit jit_wasm.vs | 1372/1430, 134 s | 1372/1430 (tree 7e10aed990) |
| TIER1 (push hook) | GREEN on every push | GREEN |

Every form not reported is a declare (forms.tsv: 0 non-declare rows unreported, 0 trips). program_runtime.vs (the F2
fix) and toolchain/records.vs aren't in corpus-emit's roster; the F2 fix is checked by the probe pair's kernel leg.
