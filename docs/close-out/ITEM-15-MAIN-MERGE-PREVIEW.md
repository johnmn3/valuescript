# Close-out item 15 — integration → main merge preview (for John's word)

Refreshed 2026-11-30 11:18 ET by ds-lanes (run 3: Wave 7 landed). Main moves only on John's word; this branch is a preview and
nothing here is pushed to main. Previous preview: 3bfc095ecd (09:20 ET, b29dafa540).

## Verdict
**Mechanically ready, not yet recommended.** integration 0345be93d3 is a clean fast-forward of main with 0 conflicts and records
stale 0 · doubled 0, but **the shipped pair was NOT relinked by the Wave 7 landing**. analyzer.vs and macros.vs still drift from the
pair (2 DRIFT, unchanged from 3bfc095ecd). Merge main at the tip that lands the pair relink, which is stream 1's next step
(bazel-vs 10:41 ET: "Wave 7 landed to integration, pair relink next"). Re-run this preview there; expect 13/13 corpus ok and new pair digests.

## Merge
- integration claude/zealous-lamport-t99phl = **0345be93d31d078a13dae778c56b95bd60921b67** (Waves 0–7 + perf; ls-remote 11:18 ET).
- main = 94aa6c80a6cd586e4fd53da510d8ae5354e3b115, **an ancestor of 0345be93d3** (`git merge-base --is-ancestor` rc 0);
  main..tip 388 commits (3bfc095ecd..tip 68). The merge is a **fast-forward with 0 conflicts**.
- This branch = 01add4f5de (a merge of 0345be93d3 into the old preview, since a force-push is not allowed) + this report commit.
  The only difference from 0345be93d3 is this doc. John's merge would take 0345be93d3 itself.
- First-parent since 3bfc095ecd: 9bc8a40600 merge of claude/bazel-w7-gate @ b687ca58a0 (W7-A jar caps, W7-B JVM runner,
  W7-C compiled leg); 8359995ffb census fix; 3d31e385d6 bazel/gen regen; 0345be93d3 in-VS stand-in removed (two execution
  points, wasmtime and JVM; in-VS follows with R7).

## Records check (clean worktree, tip tree; records.vs compiled from it, 131 s)
`wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir <tree>::/ records.wasm check records` → rc 0:
```
RECORDS-CHECK-KERNEL: 3731 kernel-port records · layout kernel · minter 6452f0b0b07e20c3 486 7c781f158d7e89af 82 7f54f5677572151f 3105 a1e26109de831770 36 b35b5bb0056b7b04 20 e91d30315ce9f4b9 2
RECORDS-CHECK: definitions 18745 · stale 0 · doubled 0 · layout value 13130 collection 2077 none 1884 · untagged 0 · unpriced 0 · minter 4e1d888718e303f1 15014 (shown equivalent per file: 564b3c62b9507ea3 772121dabcafbc4d c440d10e96da6543 f7a16406d0478f27)
```
**stale 0 · doubled 0, definitions 18745** (the same count as 3bfc095ecd). Records tree `0345be93d3:records` = 1431244da8, **unchanged**.

## Sha census at 0345be93d3 (each file's sha256 against its committed manifest)
| file | sha256 (16) | vs manifest |
|---|---|---|
| valuescript.wasm | f7a16406d0478f27 | ok (valuescript.manifest.json) |
| valuescript-core.wasm | 22123c17ccf67bb9 | ok (valuescript-core.manifest.json) |
| kernel.wasm | b131cc7434c28290 | ok (kernel-provenance.json) |
| runtime.wasm | cba89232d69736b6 | ok (kernel-provenance.json) |
| valuescript.names / .symtab | 89b2fbf1f23b2254 / 4c59e41adc52f77f | ok / ok |
| valuescript-core.names / .symtab | 8d3b3ca22b292759 / 97cb08ea07bfc7ca | ok / ok |

Every digest is **identical to 3bfc095ecd and 9c8cd10153**. `git diff --stat 3bfc095ecd 0345be93d3 -- src/vs/kernel/wasm records src/vs/analyzer.vs src/vs/macros.vs`
is empty. The pair's last landing is still CP34 (cc051fb761, 2026-11-28).

## Source drift: the pair's generation.corpus (13 sources, sourceCommit b9fbf87776) against the tree
**11 ok, 2 DRIFT, 0 missing**, unchanged from 3bfc095ecd:
- src/vs/analyzer.vs: manifest ccf9c0cd…, tree bd548d40… (c5f6bec8e1 par-seed, 696d0f9333 mapcat-c11)
- src/vs/macros.vs: manifest 2b11c405…, tree 6f471135… (696d0f9333 mapcat-c11)
- ok: reader, ir, analyzer_scope, core, jit/wasm_numtype, jit/wasm_builder, jit_wasm, jit/runtime_abi, compiler_utils, wasm/backend, wasm/encode.

## Content markers
`git grep -I -E '^(<<<<<<< |>>>>>>> |=======$)' 0345be93d3 -- . ':!records' ':!*.wasm'` → **0 hits**.

## Generated-file freshness
At 3bfc095ecd, check-build-gen-fresh compiled from that tree FAILED its Starlark half (stale gen.manifest and keys.edn, with the
analyzer/macros keys from the perf landing). Wave 7's 3d31e385d6 regenerated them at the producer, and stream 1 reports PASS x2
at 3d31e385d6. 0345be93d3 deletes tool and test files only (toolchain/invs-wasmtime.vs, invs_* tests); not re-run here.

## 1brc's report: vs-aot emit-c of toolchain/link-latency.vs fails on 3bfc095ecd
**Not reproduced at 0345be93d3.**
- vs-load and vs-aot were built from this tree's spike/chicory-selfhost/aot sources with build.c's own cc flags.
- Compile: `VS_ENGINE=wasmtime bin/vs compile toolchain/link-latency.vs -o link-latency.wasm` → rc 0, 4851806 bytes, sha256 f2bd0906baed99e4.
- Run: `vs-aot --host --inherit-env --dir /::/ link-latency.wasm --help` → "building module f2bd0906baed (key 87434c3db630) ahead
  of time · emitted the universal C in 42572 ms · 1155 C files (1147 from the object cache, 8 compiled) · compiled 85511 ms,
  linked 936 ms". It then printed the tool's usage and exited 2, which is the expected exit for --help.
- No relink happened, and between 3bfc095ecd and 0345be93d3 nothing changed in link-latency's sources, the aot sources or the
  kernel. The relink therefore cannot be what cured it. The cause is more likely 1brc's environment: a vs-aot built from an older
  tree, or its object cache. 1brc should rebuild vs-aot from the tip's aot sources and retry, and post the failing command and
  its log if it still fails.
