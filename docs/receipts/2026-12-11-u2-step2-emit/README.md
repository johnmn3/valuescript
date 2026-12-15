# U2 step 2 and the 0x108 field: per-file emit check, 2026-12-11 ET (no link, no harvest)

Tree `1177260e56` (ts/unit-2). Command `scripts/corpus-emit --out <dir> <file>` (posture pair, the tree's pair `f4717ea8c7e38ecb`).
It ran alone under `flock /workspace/bigjob.lock` from 11:49:44 to 11:57:02 PM ET. It compiles each file whole, through read, analyze, IR and
emit. It does not harvest, link or touch records/.

| file | forms emitted | unreported | time |
| --- | --- | --- | --- |
| jit/runtime_abi.vs | 178/182 | 4, all `declare` | 8 s |
| wasm/backend.vs | 298/316 | 18, all `declare` | 48 s |
| jit_wasm.vs | 1356/1414 | 58, all `declare` | 137 s |
| analyzer.vs | 1675/1744 | 69, all `declare` | 244 s |

The tool counts each file as DIED because its declares are unreported; there is no gap, wall, X or trap row. Every new or edited form
of the lane emits code (bytes): ty-long-slot-mask 1324, ty-slot-hook 351, ty-struct-impls 355, ty-impl-triples 2445,
ty-struct-impls-note! 693, ty-struct-impls-get 909, vs-deftype 5871, ty-entry-get 3188 (analyzer.vs); w5-ty-long-mask
1468, w5-guard-install 6196, -wuni-param-env-build 1057, w5-lb-plan 5188, w5-emit-lb-loop 854 (jit_wasm.vs);
def-module-for 4019 (runtime_abi.vs); d-emit-lb-loop 1576 (backend.vs).

This shows the forms compile. It does not show what they answer: the red files run only on a pair linked from these
sources, and the lane link is held (out/u2.md, 11:35 PM ET).
