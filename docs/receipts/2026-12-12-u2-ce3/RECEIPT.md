# U2 · checks for step 3's rest (the Double door, the k-carry) and the session condition (2026-12-12, ET)

One job, `flock /workspace/bigjob.lock /workspace/u2-scratch/dd.sh` (log /workspace/u2-scratch/dd.log), alone under the lock,
3:07–3:16 AM ET. Builder valuescript.wasm, pair sha 95a011effe3a3f6b. No link, no harvest.

| commit | check | result | before (25b5e60d92 receipt) |
| --- | --- | --- | --- |
| 84577e2555 Double door | corpus-emit wasm/backend.vs | 301/319 forms, 50 s | 298/316 |
| 84577e2555 Double door | corpus-emit jit_wasm.vs | 1382/1440, 143 s | 1372/1430 |
| 95b4ea108a k-carry | corpus-emit wasm/backend.vs | 301/319, 50 s | |
| 95b4ea108a k-carry | corpus-emit jit_wasm.vs | 1395/1453, 143 s | |
| 0c7b7b8597 session | corpus-emit analyzer.vs | 1689/1760, 248 s | 1689/1760 |
| each | TIER1 (commit and push hooks) | GREEN | GREEN |

Every unreported form is a declare (forms.tsv: 0 non-declare rows unreported, 0 trips, in all five rows); the unreported
counts (18, 58, 71) are unchanged, so every new and edited defn emits. corpus-emit's DIED is C's known declare defect.

Not checked here: answers. `bin/vs test` in this tree runs the installed front ("this tree's front sources are newer than
the installed front; running the installed front"), so u2_double_door_test.vs and u2_k_carry_test.vs run on the probe pair
after the re-stamp. The test command as written matched no file:
`VS_AOT_CACHE=/workspace/u2-scratch/aot bin/vs test test/xfail/type-system/u2/u2_double_door_test.vs …` → `VS-TEST: files=0`.
