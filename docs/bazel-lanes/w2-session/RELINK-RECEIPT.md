# W2-C probe relink (John 10:41 ET; coordinator 11:24 ET: `build . --link`, no --land)

Tree: claude/bazel-w2-session @ e5e48e3be4 (select-keys core fix 6360ca7b32 + its harvested records).
Command (12:00–12:09 PM ET, niced, under /workspace/1brc-z/bigjob.lock; JOB-QUEUE down): toolchain/vs-build.vs compiled (VS_ENGINE=wasmtime bin/vs compile toolchain/vs-build.vs), then
`vs-aot --host --inherit-env --dir /::/ vs-build.wasm build <tree> --link <lane>/link1` with VS_HOST_CMD set — exactly what `vs build --link` runs (the native front's own rebuild failed twice: 'cannot write ~/.cache/vs-tools/attach-sourcemap-*.wasm').
vs-build spawns its own link step; nothing was run by hand. No --land: nothing installed into src/vs/kernel/wasm.

```
VS-BUILD stale set: 0 records in 0 files (12:03:42 PM ET)
VS-BUILD kernel ports and corpus harvest side by side (jobs 8) (12:03:43 PM ET)
VS-BUILD RECORDS-CHECK: definitions 18634 · stale 0 · doubled 0 · layout value 13057 c (12:04:46 PM ET)
VS-BUILD linked /workspace/bazel-vs-impl/lanes/session-int/link1/link/byform.wasm 58230764d733f3bd (12:09:13 PM ET)

preflight: bytes layer EQUAL (12:05:40 PM ET)
KERNEL_KEYSTREAM=1 · kernel.wasm sha b131cc7434c28290 (12:05:40 PM ET)
SYMTAB-SEAL: /workspace/bazel-vs-impl/lanes/session-int/link1/link/template.symtab (109408 B table of template.wasm)
TEMPLATE: built from records by this link — 1881369 B sha ceb3e99b3b947692 in 28s (12:06:08 PM ET)
stream: 7707 modules, 7707 non-empty (12:06:08 PM ET)
DROPDEL: template ceb3e99b3b947692 (1881369 B) · member rows 255 · records 7707 · orphans 0 · source-absent 0 · dropped 0 · kept by the guard 0 -> the drop list dropdel.txt (0 function(s))
  DECLARED-STALE vs.core/init: not a source-absent orphan of this template
pairlink rc=0 wall=39s Z 405 14167 19476 19881 L 19118731 13798 5 9104 L 0 0 0 32 D 0 0 0 0 
SYMTAB-SEAL: /workspace/bazel-vs-impl/lanes/session-int/link1/stream/all.symtab (528000 B table of all.wasm)
DROPDEL-VERIFY: 0 dropped · rows naming them 0 · stubs 0/0 · reachable 0 (0 shadowed arms discounted over 0 trampolines, 0 bucketed; 19498 of 19903 functions reachable from 9240 roots) -> OK
link round 1: pairlink L 19118731 13798 5 9104 · drop 0 · verify rc=0 (12:08:23 PM ET)
byform VALID: 19118731 B sha 58230764d733f3bd (12:08:34 PM ET)
unresolved callees rc=0: UNRESOLVED-CALLEES: sites=1096 names=48 allowed=1096 stale=0 -> CLEAN (12:09:13 PM ET)
arm check rc=0: ARM-CHECK: sites=23290 names=59 arms=562 unserved=9 -> CLEAN (12:09:13 PM ET)
BYFORM-LINK DONE (12:09:13 PM ET)
```

Artifacts (not committed: a 19 MB builder in the tree is the landing's install): link1/link/byform.wasm sha256 58230764d733f3bd30a83886ad28999695383c7053c460fc8d3aa75479fd1504, template.wasm ceb3e99b3b9476920f74061cebcd2baf4f0df6427cd5e54925913db2a97b0792.

## Scratch probe core (12:22–12:30 PM ET; John's 10:41 order, parent 12:19 ET) — uncommitted, not installed
Scratch dir outside the tree: lanes/session-int/scratch-core/pair = a copy of src/vs/kernel/wasm with valuescript.{wasm,names,symtab}
replaced by the relinked builder (byform 58230764d733f3bd) and valuescript-core.{wasm,symtab,names,modules} derived from it as the
landing derives it: compiled toolchain/core-modules.vs over the builder + toolchain/core-set.tsv, then the builder's own core verb
(`valuescript.wasm core drop core.drop valuescript.wasm`), then the core's symtab seal (compiled toolchain/symtab.vs).
```
CORE-MODULES: 19903 functions · template roots 8951 · whole names: 389 rows kept + 813 lib functions they and the roots reach, 981614 B of code · drop lib 2108 rx 18 · rx reached by 31 named functions · leaves 3551 -> scratch-core/core/valuescript-core.modules
core verb walk: E 7535 292980 0 0 (no coarse fallback)
SYMTAB-SEAL: scratch-core/core/valuescript-core.symtab (197696 B table of valuescript-core.wasm)
scratch core: 3419114 B sha256 4d3753a3b62db1f32ea13dea45cbae961b546e4128f38a8dea0cfa47384232b9 (shipped core 3418708 B 22123c17ccf67bb9)
```
Compiled probe `(prn (select-keys {:a 1 :b 2} #{:a}) (select-keys {:a 1 :b 2} [:a]))`:
- VALUESCRIPT_PATH=<scratch>/pair/valuescript.wasm (core beside it): `{:a 1} {:a 1}`
- shipped pair (src/vs/kernel/wasm): `{} {:a 1}`
test-xfail/collections/select_keys_keyseq_test.vs (copied into test/vs for the run only, then removed; VS_ENGINE=wasmtime bin/vs test):
- scratch pair: PASS (9 passed, 0 failed)
- shipped pair: FAIL (6 passed, 3 failed)
Nothing from the scratch pair is committed or installed; the test move to test/vs and the repl_build.vs workaround revert are
after-landing steps (landing: toolchain/vs-build.vs build . --link --land, by the landing seat).

## Gate harness real-fixture keys (12:44–13:05 PM ET) — merge d9432b1872
claude/bazel-w2-gate @ d7c55e8104 merged (3 conflict hunks: build_engine.vs docstring, ours kept with its settle-told /
outcomes / diverged code; wave2_gate_test.vs requires + driver, driver stays repl-build-driver; D2 block theirs).
Producer fix (repl-build): script-run! reads a :from-file step's units' :source files and keys them as open! does;
script-graph applies each unit's :action. Keys re-derived (provenance: tree d9432b1872, VS_ENGINE=wasmtime, build-repl
compiled from toolchain/build-repl.vs, script-run! over test-fixtures/build/mini with the VS-leg fields, fresh CAS):
mini.core 685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379 · mini.app
4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970 · mini.unused
afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b — equal to ENGINE-B-key-table.edn
(claude/bazel-w3-engineb-keys). Suites 15/15 (14 + build_engine_real_keys 13/0; wave2_gate 19/0), RECORDS-CHECK 18634 ·
stale 0 · doubled 0, REPL 7/7/7, J2 7 built / 7 t2 / 7 t3 (wall 0.3 s). bb splint: no files in scope (.vs).
