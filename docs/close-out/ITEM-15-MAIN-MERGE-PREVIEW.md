# Close-out item 15 — integration → main merge preview (for John's word)

Refreshed 2026-11-30 09:20 ET by ds-lanes (Coordinator ORDERS 9:20 AM ET 2026-11-30; John t216u 09:11 ET). Main moves only on John's
word; this branch is a preview and nothing here is pushed to main. Previous preview: 9c8cd10153 (02:22 ET entry).

## Merge
- integration claude/zealous-lamport-t99phl = **3bfc095ecd414e0f658367a8ec2f037c592c676c** (Waves 0–6 + perf landing; ls-remote).
- main = 94aa6c80a6cd586e4fd53da510d8ae5354e3b115 — **an ancestor of 3bfc095ecd** (`git merge-base --is-ancestor` rc 0);
  `git rev-list --left-right --count main...3bfc095ecd` → 0 320. The merge is a **fast-forward, 0 conflicts**.
- This branch = 3bfc095ecd + this report commit (docs only). John's merge would take 3bfc095ecd itself.
- First-parent since the last preview: 247691448e / aca968c57d Wave 6 landing (w6-prep 136fe7427c, w6-gate 433950dae1);
  c5f6bec8e1 Perf-C unit 1 (par-seed a46c023d1c); 696d0f9333 + 289bf659b5 perf landing (perf-mapcat-c11 d4c0ed7fed,
  analyzer records re-harvested); 3bfc095ecd perf receipts.

## Records check (clean worktree of 3bfc095ecd, dirty 0)
`VS_ENGINE=wasmtime nice -n 10 bin/vs compile toolchain/records.vs -o ../item15-records.wasm` → rc 0 (09:13:20–09:16:33 ET);
`wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir <tree>::/ ../item15-records.wasm check records` → rc 0 (09:16:33–09:20:16 ET):
```
RECORDS-CHECK-KERNEL: 3731 kernel-port records · layout kernel · minter 6452f0b0b07e20c3 486 7c781f158d7e89af 82 7f54f5677572151f 3105 a1e26109de831770 36 b35b5bb0056b7b04 20 e91d30315ce9f4b9 2
RECORDS-CHECK: definitions 18745 · stale 0 · doubled 0 · layout value 13130 collection 2077 none 1884 · untagged 0 · unpriced 0 · minter 4e1d888718e303f1 15014 (shown equivalent per file: 564b3c62b9507ea3 772121dabcafbc4d c440d10e96da6543 f7a16406d0478f27)
```
**stale 0 · doubled 0.** Definitions 18634 → 18745 (+111: Wave 6 + perf landings).

## Sha census at 3bfc095ecd (`git cat-file -p 3bfc095ecd:src/vs/kernel/wasm/<f> | sha256sum`)
| file | sha256 | bytes | committed record |
|---|---|---|---|
| valuescript.wasm | f7a16406d0478f27f7740dc58af89b58665227478c30016310ecd5514be90a8b | 19118325 | valuescript.manifest.json |
| valuescript-core.wasm | 22123c17ccf67bb9cdb642407084944431226ddb8f97173e31180365eeb4fa96 | 3418708 | valuescript-core.manifest.json |
| kernel.wasm | b131cc7434c28290f411ff588f6002f928e80bdd6031a0b28016975ae466db9b | 404545 | kernel-provenance.json |
| runtime.wasm | cba89232d69736b677381e822cca196af87c4290ccc52248ef11c384cc898bbd | 16295 | kernel-provenance.json |
| valuescript.symtab | 4c59e41adc52f77faef2d595a1b89d1cf31456ad0a939259a427c3dbf6f069d0 | 528052 | valuescript.manifest.json |
| valuescript.names | 89b2fbf1f23b22542030f0165604374be60e62d41839d482830d0da248ee2b16 | 507494 | valuescript.manifest.json |
| valuescript-core.symtab | 97cb08ea07bfc7ca09c6166b67d1a1a7f2ca4777fdafbde1a402f5b0960be84c | 197748 | valuescript-core.manifest.json |
| valuescript-core.names | 8d3b3ca22b2927592315b441cc1ac658ff23cc70047555610e6cbb97c15390ef | 146476 | valuescript-core.manifest.json |

All equal their manifests, and all are **unchanged from the 9c8cd10153 preview** — the shipped pair was not relinked by the
Wave 6 or perf landings. Records tree: `git rev-parse 3bfc095ecd:records` → 1431244da8a8ecf23449f6874bef75ec6c8a987c
(was e9c8078083 at 9c8cd10153).

## Content markers
- Conflict markers: `git grep -I -E '^(<<<<<<< |>>>>>>> )' 3bfc095ecd -- ':!records' ':!*.wasm'` → **0 hits**.
- Text vs module vintage — sha256 of each valuescript.manifest.json generation.corpus source (13) vs the manifest:
  **11 ok, 2 DRIFT, 0 missing** (at 9c8cd10153: 13 ok):
  - src/vs/analyzer.vs — manifest ccf9c0cda57d…, tree bd548d4053f6… (changed by c5f6bec8e1 par-seed → c468c63c, then 696d0f9333 mapcat-c11)
  - src/vs/macros.vs — manifest 2b11c4058cd2…, tree 6f4711356fb0… (changed by 696d0f9333 mapcat-c11)

**Reading:** the records agree (stale 0 · doubled 0), but the shipped pair's text vintage is the pre-perf one. The perf fixes are
on integration only as records; they take effect when the pair is relinked from the records. That relink is ordered
into the Wave 7 landing (Coordinator 9:10 AM ET to stream 1). **Recommendation:** John's main merge should take the
integration tip AFTER that relink lands, so main's pair and its sources agree; re-run this preview at that tip
(expect 13/13 ok and new pair digests). Merging 3bfc095ecd as-is is mechanically a clean fast-forward but ships a pair
whose analyzer/macros predate their sources.
