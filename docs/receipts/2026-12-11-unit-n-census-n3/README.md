# Unit N, step N.3: the census on the tree L1 leaves — the work list of N.4–N.6

2026-12-11, 10:01 PM – 10:06 PM ET. Tree: branch `ts/unit-n` at `18c624a00`, whose sources are the merge `45982a3f0`
(main `118cc688a50` plus the coordinator's `ef85e5f0046`, `4329607cdf1`, `73bbd6d735a`, and every change of L1's
frozen change list, `docs/type-system/UN-one-number-system.md` §9 "THE ONE PROBE PAIR"). L1 has not landed: its
probe pair waits for main to carry the harvest fix (§9, "N.2 the probe pair"). The census reads text, so it is run on
the tree L1's pair will be built from; a merge of main before that build touches `boot.vs`, a kernel port whose body
the census does not walk (N.0's receipt §4, limit 4).

## 1. What was run

The tool and its command are N.0's (`docs/receipts/2026-12-11-unit-n-census/README.md` §1), the tool compiled again on
the tree's pair:

```
bin/vs compile toolchain/num-census.vs -o .work/census-n3/num-census.wasm
src/engine/aot/out/vs-aot --host --inherit-env --dir $PWD::/ .work/census-n3/num-census.wasm \
    --rows <home>.<run>.rows.tsv --counts <home>.<run>.counts.tsv <file.vs> …
```

- The compile: 103.2 s, 9:58:56 – 10:00:39 PM ET; the tool `6869af487525c612`, the pair `f4717ea8c7e38ecb`.
- The check N.0 made, made again first: `src/vs/cst.vs` (unchanged since N.0) answers 46 sites (bits 13, class 3,
  text 30), its rows byte-equal to N.0's.
- The files: `git grep -l ':vs/lang' -- '*.vs' '*.clj'`, 712 (N.0: 711). The one added is
  `test/xfail/type-system/un/un_mode_test.vs`, which names the marker in its docstring and carries none (§3).
- The homes are N.0's, assigned by path (the thirteen corpus files of `docs/build.md`; `src/vs/main/` the front;
  `src/vs/kernel/` the kernel ports; the rest of `src/vs/` `src-vs`; `src/<d>` `src-<d>`; `test/<d>` `test-<d>`;
  `bazel/rules_vs`; the top directory otherwise). On N.0's tree this assignment gives N.0's file count in every home.
  A file over 300,000 bytes runs alone, as at N.0 (the corpus's five, the kernel ports' six, `src/vs/wasm/parse.vs`,
  `test/kernels/…/eve_codec.vs`).
- The run (`sweep.txt`): 38 runs, every one exit 0, no file unread; the tool's wall clock summed over the runs 342.7 s.
  The driver was a scratch shell loop, not kept, as N.0's was; each run is the command above, and `sweep.txt` names it.

## 2. The files here

Only the homes whose files changed since N.0 are here. Every other home's `<home>.rows.tsv` and `<home>.counts.tsv` is
byte-equal (`cmp`) to N.0's in `docs/receipts/2026-12-11-unit-n-census/`, and is read there.

- `corpus.rows.tsv`, `corpus.counts.tsv`, `test-vs.rows.tsv`, `test-vs.counts.tsv`, `test-xfail.rows.tsv`,
  `test-xfail.counts.tsv`: the homes whose sites changed (§3).
- `src-vs.rows.tsv`: the same sites as N.0's (its counts file is byte-equal to N.0's); 283 rows carry new line numbers,
  221 in `src/vs/toolchain/records.vs` and 62 in `session.vs`, the two files L1 edited for the overflow key.
- `totals.tsv`: N.0's columns and home order.
- `changes.tsv`: every site N.0 had and this run has not (`gone`) and the reverse (`new`), a site keyed by file, class,
  head and text, not by its line (L1's edits move lines).
- `sweep.txt`: the run's own lines.

## 3. The counts, and what changed

712 files, **18,342 sites** (N.0: 711, 18,303): div 182 · bits 1,558 · toint32 202 · wide 171 · ovf 18 · eq 28 ·
class 932 · print 139 · text 14,177 · byte 284 · hint 0 · declare 624 · hash 27. Every home but three answers N.0's
counts exactly. The three, and every site that moved (`changes.tsv`: 5 gone, 44 new):

| home | N.0 | N.3 | the sites | why |
| --- | ---: | ---: | --- | --- |
| `corpus` | 2,039 | 2,042 | new: `analyzer.vs` `declare __vs-long-overflow-throw?`; `core.vs` `class` ×2, the literals `9.223372036854776E18` and `-9.223372036854776E18` | L1: the kernel row the analyzer asks the mode of (§2.4a), and the saturating cast's bounds (§2.1 D3) |
| `test-vs` | 252 | 250 | gone: `ns_marker_clojure_prefix_test` and `ns_marker_js_prefix_test` `ovf thrown?` ×1 each, `numerics_strings_test` `ovf` ×2 and `wide` ×1; new: the three files' `ovf try` ×1 each | L1's N.2 item 4: the overflow rows restated to answer both modes (`try` … `ex-message`) |
| `test-xfail` | 28 | 66 | new: `un_mode_test.vs` `text` ×38 | the file added; it carries no marker |

`un_mode_test.vs` is in the list because it spells the marker in its docstring (the ruling it pins: "a per-file
semantics marker of the shape of {:vs/lang true}, ruled never to exist"). It is no work item: there is no marker to
drop. A gate that greps for the marker at N.6 would name it; its docstring can spell the marker without the colon then.

## 4. The work list, by step (§3 of the unit's spec)

The rows are the reading list; a site is a place the two models can differ, not a place they do (N.0's receipt §4).

| step | files | sites | the homes |
| --- | ---: | ---: | --- |
| N.4.1 `src/vs` outside the corpus and the front | 136 | 7,899 | `src-vs` |
| N.4.2 `toolchain/*.vs` | 80 | 2,849 | `toolchain` |
| N.4.3 the shims | 238 | 2,566 | `src-java` 184 / 1,964 · `src-js` 18 / 297 · `src-goog` 10 / 156 · `src-clojure` 24 / 145 · `src-cljs_thread` 1 / 4 · `src-javax` 1 / 0 |
| N.4.4 the apps | 94 | 1,847 | `src-edit` 45 / 1,150 · `src-veil` 27 / 500 · `test-veil` 22 / 197 |
| N.4.5 bazel, the engine, vendor, the image runner | 35 | 542 | `bazel-rules_vs` 28 / 254 · `src-engine` 5 / 135 · `docs` 1 / 153 · `vendor` 1 / 0 (no `src/repl` file carries the marker) |
| N.4.6 tests and fixtures | 41 | 265 | `test-vs` 18 / 218 (without the three `ns_marker_*` tests) · `test-xfail` 13 / 28 (without `un_mode_test.vs`) · `test-hosts` 2 / 11 · `test-vs-e-new` 1 / 8 · `test-fixtures` 7 / 0 |
| N.4.7 the front [packs] | 2 | 105 | `front` |
| N.5 the kernel ports | 69 | 157 | `kernel-ports` 63 / 140 · `test-eve-kernel` 1 / 14 · `test-kernels` 5 / 3 |
| N.6 the corpus | 13 | 2,042 | `corpus` |
| N.6 retired, not rewritten | 3 | 32 | `test/vs/ns_marker_clojure_prefix_test.vs` 14 · `ns_marker_js_prefix_test.vs` 14 · `ns_marker_opt_in_test.vs` 4 |
| no marker | 1 | 38 | `test/xfail/type-system/un/un_mode_test.vs` |
| **all** | **712** | **18,342** | |

N.4 is 626 files and 16,073 sites with the front, 624 and 15,968 without it. Its order is the spec's: a library before
its users (N.4.1 first). N.4 and N.5 need L1's pair to check their rewrites (§2.6: "its tests pass; the marker is
dropped; its tests pass again" — the second model is L1's table, and the recipe spells sites with N.1's byte
functions, which reach a program through L1's pair), and a source edit made before L1's probe pair is built would ride
into that pair's frozen change list. They start once L1's pair stands.
