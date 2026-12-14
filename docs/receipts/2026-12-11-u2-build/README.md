# U2 probe-pair build, 2026-12-11 ET (branch ts/unit-2)

Tree: `e693dbeed6` = merge `8a449d3cf0` of `claude/brave-babbage-fnyrq0` (`73bbd6d735a`, which is `118cc688a50` plus
`ef85e5f004`, `4329607cdf` and `73bbd6d735`) + step 1 + the step 3 LONG arm + THE BOUND EDGE. The pair is
`src/vs/kernel/wasm/valuescript.wasm`, sha256 `f4717ea8c7e38ecb…`. Command: `flock /workspace/bigjob.lock bin/vs build --link /workspace/ts-unit2-link`.

| file | what |
| --- | --- |
| `link1.txt` | build 1, 20:49:56–21:05:07 ET (911 s). The first launch compiled toolchain/vs-build.vs: 20:49:56 → stale set 20:59:11. HARVEST REFUSED, one E row: an extra `)` in `d-long-test` (backend.vs 1079:204), from step 3's commit `4b8e855c5e`. Fixed in `e693dbeed6`. |
| `corpus-emit.txt` | `scripts/corpus-emit wasm/backend.vs` 298/316 forms, `jit_wasm.vs` 1346/1404. Every unreported form is a `declare` (18 / 58), so every defn emits. The tool counts those files DIED. |
| `link2.txt` | build 2, 21:59:22–22:07:06 ET (464 s; stale set 24 = the edited forms, at 22:00:43). It ends `RECORDS-CHECK: definitions 19448 · stale 116 · doubled 0`, rc 1, and no link. |
| `records-changed.txt` | the harvest's 116 RECORDS-CHANGED, plus RECORDS-DELETED `w5-rung-mt-static` |
| `records-expected.txt` | the 24 forms from U2 §3.1's frozen list (`w5-rung-mt-static` is deleted, not changed) |
| `records-unexpected.txt` | the 92 records that changed but were not expected |
| `records-stale.txt` | all 116 are stale for a single reason: "minted by f4717ea8c7e38ecb, which diverged from the tree's builder of record fcd4192b7ff4b5b6 (shown by vs.jit-wasm/ir-node-shapes: same span and dependencies, different output)" |

Reading: the 24 expected forms all changed. The divergence witness `ir-node-shapes` is not edited (its code went from 2,263 to 2,031
bytes under the new minter), so the minter itself emits differently from the jit_wasm records' builder of record. While the
check reads the merged pair as diverged, the 92 unexpected records cannot be split into this unit's effect versus the
minter's. Some of them inline an edited form (`d-emit-t1-loop`, `d-emit-idoor`, `d-emit-tail-node`); others share no
dependency with any edit (`w5-rng-*`, `ir-node-shapes`). The harvest's record changes were not kept; the tree is back at the commit.
