# Re-freeze report — the frozen pair and the rename-wave artifacts

Measured 2026-10-07 (US Eastern) on branch `claude/refreeze`, base `19371a6` (origin/main). Every number below was
read on this box from the command beside it; wasmtime 45.0.1, wabt 1.0.39, Node 24.

## Verdict

The pair was already re-frozen before the base: `2034bf86` (2026-10-04) landed `vs/toolchain/vs1-freeze`'s output
for the freeze-input commit `5405283e`, and the same Phase 3 work removed every rename-wave artifact the brief lists
(`CAMPAIGN-REMAINDER.md`, "Phase 3 — the re-freeze: DONE"). At the base, `vs1_node.wasm` is that freeze's output byte
for byte (its 2,601 export names are its manifest's `memberNames`, in order). There is no second freeze to run: the
pair's code is never compiled again, `vs1-freeze` only respells names and runs only at a commit that still holds the
rename map (`5405283e`), and the landing below keeps no pair member whose source has moved (`kept=82
kept-changed=0 orphans-changed=0`).

What this branch changes:

| commit | change |
|---|---|
| `85ef44e` | `leg-names.json`'s `about`: two inaccuracies corrected (below); `legs`, `byname` and `direct` byte for byte as before |
| `b4b8fb5` | `vs/toolchain/vs1-freeze.vs`: the freeze's corpus is the pair's own ten modules. The re-prove `build.md` names had stopped working at the base (below) |
| this commit | `docs/land38-closeout-plan.md` item 8 (the re-freeze checklist) recorded as done; this report |

No baked artifact is committed. The bake's eight landed files and the rebuilt `kernel.wasm` were installed in the
worktree for every measurement and are not in any commit, as in the UP1 final collation.

## The brief against the tree

| the brief says | measured at the base | how |
|---|---|---|
| `vs1_node.wasm` still carries the old symbol names | re-frozen: sha `576f280e761f…`, 1,419,741 B — `2034bf86`'s; its 2,601 export names are its manifest's `memberNames` | `sha256sum`; `wasm-objdump -j Export -x` |
| `ground.json` has a `renamed` table (427 entries) | no `renamed` key: the file is `about`, `guards` and 429 `rows`; `2034bf86` deleted the table (−428 lines) with the 83 rows only the old spellings reached | `python3 -c 'json.load(…).keys()'`; `git show --stat 2034bf86` |
| `leg-names.json`'s `about` names files that no longer exist | every file and symbol it names exists (`bake.vs`, `vs1_node.wasm`, `boot.wat` `$lk_prog`, `program-runtime.wat`'s `leg:` exports, the `HOST-LEG!` / `LEG!` / `CALL/` names). Two statements were wrong: it said every key is a pair import, and it called `h.E` "heq" | `wasm-objdump -j Import -x vs1_node.wasm` against the three tables; `grep` |
| `vs.core` holds four call-by-name trampoline defns, live through `utility.call-by-name-0/2/3` | none is defined anywhere under `vs/src`; the freeze dropped their four exports | `grep -rnE '\(defn-? (enable-swap-log\|…)'` |
| the `js/$` host-bridge family is already out of `core.vs` | it is in `core.vs`: the 13 transient defns and `vs-set-default-cmp` (`:700`–`750`), `vs-sorted-map` / `vs-sorted-set` (`:752`–`761`), `vs-json-escape-str` (`:3008`). 15 of them are `generation.kept` members of the landing below, so their source must stay the pair's; the two sorted ones stay for their link keys. It stays (closeout plan item 8) | the landing's `valuescript.manifest.json` `generation.kept` |
| wasmtime 45.0.1 is at `/usr/local/bin` | absent; installed from the v45.0.1 release tarball. wabt from `npm i wabt@1.0.39` | `wasmtime --version` |

Two more readings at the base, which the bake below answers:

- **Freshness: STALE.** The committed builder is the landing of `c1b40f2e3` (`f87257fca`); nine corpus files changed
  after it (the UP1 merges), and one kept member's source changed (`vs.reader/vs-read-number-radix`):
  `corpus-drift files=9 kept=83 kept-changed=1 … -> STALE`. The UP1 final collation baked those sources (its bake 5)
  but did not commit the landing.
- **Battery: gate 10 RED.** The committed builder, running the base's `core-minimal.vs`, trips:
  `RUN-TRIP form 168 vs.core/prog-h-pr-install!`. Gates 1–9 pass.

## The pair

| | |
|---|---|
| file | `vs/src/vs/kernel/wasm/vs1_node.wasm`, unchanged by this branch |
| size, sha256 | 1,419,741 B, `576f280e761fec28c87b5ffe4e453c635c44ba57184e97e44630457efe50db3b` |
| sections | Type 73 · Import 33 · Function 2,842 · Global 844 · Export 2,601 · Code 2,842; no data, no custom section |
| validation | `wasm-validate --enable-threads --enable-exceptions` (wabt 1.0.39): OK · `wasmtime compile -W threads=y -W shared-memory=y -W exceptions=y` (45.0.1): OK |
| the freeze re-proved | `bash vs/toolchain/vs1-freeze <work> 5405283e` (no `--land`; 11:43:45–11:44:42 PM): `VS1-FREEZE: exports renamed 330 · dropped 4 (vs.macros/autoWalkForm vs.core/enable-swap-log vs.core/disable-swap-log vs.core/notify-remote-watches) · strings respelled 323 of 1907 · ground rows dropped 83 · sourceDigests 1395 of 2500 members · 1420047 -> 1419741 B`; `VS1-FREEZE-RERUN` byte-identical; `VS1-FREEZE-CHECK`: every section but Export byte-identical, Export 2,605 → 2,601. `cmp`: `vs1_node.wasm` and `vs1_node.manifest.json` identical to the committed files; `ground.json` identical to `2034bf86`'s (the base's adds two rows, `a532287`) |

**The re-prove was broken at the base.** `vs1-freeze.vs` `load-corpus` read every file of `vs.toolchain.manifest`'s
`ns-file`. The DSL-backend flip grew that list from the ten files the pair was compiled from to thirteen, while the
driver hands the tool the ten at the freeze-input commit. So the run stopped at its plan: `RUN-TRIP … read-file:
cannot read …/plan/corpus/vs/src/vs/compiler_utils.vs` (11:42:22 PM). `b4b8fb5` makes the tool read the `ns-file`
entries whose file is one of the pair manifest's `modules` (`reader` … `runtime_abi`). The run above is with the fix.

## The bake

Inputs: `85ef44e` (the base plus the `about` correction) and `kernel.wasm` rebuilt from the base's kernel sources
(`vs/scripts/kernel-rebuild`, 10:42:41–10:45:04 PM: 1,022 bodies, 26 windows, 1,331,565 B of WAT; `wat2wasm
--enable-threads --enable-exceptions --enable-multi-memory` → 157,197 → 157,210 B, valid). The change list was frozen
before the cut.

```
CHAIN_SOURCE_COMMIT=HEAD CHAIN_REPLACED_REV=HEAD bash vs/toolchain/chain <work> cut gen1 gen2 gen3 land compare
```

Alone on the box, 10:45:19–11:02:24 PM (17:05):

| stage | receipt | UP1 bake 5 (`COLLATE-FINAL-REPORT.md` §3) |
|---|---|---|
| cut (2:50) | `cut: 2180811 B sha 48727e68dc0f2e5c in 137s · SYMTAB-VERIFY … 4611 rows … OK` | 2,180,811 B `48727e68` |
| gen1 (4:12) | 148 windows, dead 0 · `pairlink L 6204452 5325 4 6567 · drop 583` · `gen1 VALID: 6204452 B sha d1069c0f9d27bac1` · smoke `42 hi! 55 1` · minis 6 | 6,204,452 B `d1069c0f` |
| gen2 (4:46) | 148 windows, dead 0 · `pairlink L 3995139 5342 5 6590 · drop 583` · `gen2 VALID: 3995139 B sha 570ba33834fb6afa` · smoke `42 hi! 55 1` | 3,995,139 B `570ba338` |
| gen3 (4:11) | `gen3 VALID: 3995139 B sha 570ba33834fb6afa` | 3,995,139 B `570ba338` |
| **fixed point** | **`FIXED POINT: gen3 == gen2 (3995139 B, sha 570ba33834fb6afa) — .wasm, .symtab, .names`** | the same |
| land (1:06) | `kept=82 orphans=0 dropped=583 members=4558` · the core's walk `E 2034 59449 0 0` (no coarse fallback) · core 1,473,540 B `ee8e31ed80669442`, 6,509 functions · `SYMTAB-VERIFY` OK for both (6,921 and 3,944 rows) | kept 82 · `E 2034 59449 0 0` · core `ee8e31ed`, 6,921 / 3,944 rows |
| compare | all eight `DIFFERS` from the committed files — the committed builder is `c1b40f2e3`'s landing, not bake 5's | — |

**The landing reproduces.** A second, independent chain over the same sources wrote bake 5's bytes at every stage:
the cut, gen-1, the fixed point and the core. The full sha256s: builder
`570ba33834fb6afa69d3e1026d51034f6070fea817c75165a821a907ed23eb02`, core
`ee8e31ed80669442796533d7ab436d856acb4b75aab74f4aa5670c5ac3c70d14`.

**The `about` correction is inert on the bytes.** The cut is bake 5's byte for byte; the only difference the edit
makes is the cut manifest's provenance row (`gen.legNames.sha256` `e10900027c7c8a18…`, the base's file
`789386b0ac1010ac…`). `bake.vs` `load-inputs` reads `legs`, `byname` and `direct`; nothing reads `about`.

## Removed artifacts, and what still names them

| artifact | removed in | what in the tree still names it |
|---|---|---|
| `vs/toolchain/pair-spellings.tsv`, `vs/toolchain/respell.vs` | Phase 3 (`CAMPAIGN-REMAINDER.md`) | `vs/toolchain/vs1-freeze`, which reads them at its freeze-input commit with `git show` (never from the tree), and its documentation (`build.md` "Freezing the pair", `toolchain/README.md`). Not tracked: `git ls-files` finds none |
| `vs/scripts/the-link/renames.py`, `renames-supplement.tsv` | Phase 3 | the same: `vs1-freeze` at its freeze-input commit, and its documentation. Not tracked |
| `ground.json`'s `renamed` table | `2034bf86` | `vs1-freeze`, at its freeze-input commit. `bake.vs`, `toolchain/bake.vs`, `chain`, `bake-cut` and `check-artifact-freshness` contain no `renamed` |
| `boot.wat`'s comment naming `leg-names-check.py` | Phase 3 | only the two ledgers that record its removal (`CAMPAIGN-REMAINDER.md`, `docs/land38-closeout-plan.md`); `git grep leg-names-check -- vs` is empty |
| `vs.core/enable-swap-log`, `vs.core/disable-swap-log`, `vs.core/notify-remote-watches`, `vs.macros/autoWalkForm` | exports `2034bf86`; source Phase 3 | no defn, no pair export, no ground row, no symtab row (both landed symtabs: 0). No dispatcher arm can name them: an arm comes from a ground row or a pair export whose tail is the name (`bake.vs` `plan-names`, `alias-arms`, `leg-arms`), and the pair exports no tail `<name>`, `vs-<name>` or `-c2-<name>`. The pair's frozen code still interns the four strings (`vs1_node.manifest.json` `internedStrings`), so the landing's `.names` carry `TRIP!<name>` for them — the bake's named trap for every string the pair interns (`plan-named-traps`: the builder's 1,908 `TRIP!` entries are the pair's 1,906 non-empty interned strings, `TRIP!__UNKNOWN_NAME_OFFSET__` and `TRIP!vs.jit/emit-top-level`). The toolchain's test fixtures keep them as recorded inputs (`toolchain/fixtures/linktools/repo-tree`, and `toolchain/fixtures/vs1_node.wasm`, the pre-freeze pair as the wasm reader's sample module) |

## Gates

On the worktree with the landing installed (the bake's eight files and `kernel.wasm`):

| gate | result | command |
|---|---|---|
| suite | **`VS-TEST: files=267 pass=266 fail=0 walled=1`** (11:06:31–11:41:10 PM, 34:39). The one wall is the known `vs/epoch_large_scale_test.vs` (`WALLED(run trap)`); UP1 read the same on these bytes. The runner exits 1 whenever a file walls | `VS_TEST_TIMEOUT=60 vs/bin/vs test -v` |
| gate battery | **10 PASS, `RESULT: GREEN`** — at `85ef44e` (11:03:41–11:06:15 PM) and again at `b4b8fb5` (11:45:40–11:48:15 PM) | `bash vs/scripts/gate-battery` |
| UP1 smoke | **`UP1: cases=23 pass=23 fail=0`**; `UP1: every verdict matches test/up1-conformance/receipts/collate-final-570ba338.tsv` (11:41:19–11:42:07 PM) | `bash test/up1-conformance/run --smoke --check-receipt test/up1-conformance/receipts/collate-final-570ba338.tsv` |
| `js-census --check` | `JS-CENSUS-CHECK: generated=0 lang-src=0 other=0 policy-files=41 js-refs-files=19 listed-but-gone=0 refusals=0 -> OK` (also battery gate 4) | `bash vs/scripts/js-census --check` |
| `check-wasm-ratchet` | `check-wasm-ratchet OK: 0 JavaScript files and 0 __vs_* bridges under src/vs` (also battery gate 1) | `bash vs/scripts/check-wasm-ratchet` |
| freshness | **FRESH** at `04bb3fd6` (`85ef44e` plus the eight landed files, written through a temporary index; no branch moved) and at `c00b34bc` (`b4b8fb5` plus the same eight): `gen=570ba3383 source=85ef44e96 … corpus-drift files=0 kept=82 kept-changed=0 orphans-changed=0 core=ok sidecars=ok -> FRESH` | `bash vs/scripts/check-artifact-freshness --rev=<commit>` |

The battery's own freshness line reads the committed builder at HEAD and so prints STALE, as it did at the base:
the branch commits no baked artifact.

## Found, not changed

- **Campaign narration in `ground.json`.** 66 of its 94 `why` strings name waves, acts, lanes and dates
  (`"wave-9 Act 2, lane E9 r4: …"`, `"Act 1 closing batch class 2 (2026-09-12): …"`). The bake does not read `why`
  (`bake.vs` has no `"why"`), so
  plain reasons can replace them as `about` was replaced: the cut keeps its bytes, and only the cut manifest's `ground`
  row changes. It is the same no-fingerprints class, but not rename-wave scaffolding, and each reason has to be
  re-derived from its row, so it is left for its own pass.
- **`vs1-freeze` runs only at `5405283e`.** The driver refuses any commit without `renames.py`, so it can re-prove the
  committed pair but cannot freeze from a later tree. It is the last rename-wave tool in the tree. It stays as long as
  the pair's provenance is meant to be re-provable from the tree.
- **`jit/runtime_abi.vs:285`** still glosses `ra-E` as "heq" in a comment. It is a corpus file, so the comment changes
  at the next landing, not here.
