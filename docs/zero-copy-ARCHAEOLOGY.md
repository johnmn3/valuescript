# Zero-copy flat machinery: archaeology (2026-12-06, ET)

What was built toward "zero-copy views over flat data until a sink, persistent only on entry to an atom"
(binary-native.md §1, 2026-11-24), where it lives, and why today's byte paths do not take it. Evidence only; nothing is
fixed here. Linked from `docs/binary-migration-STATUS.md`.

**Method.** valuescript: a full mirror of johnmn3/valuescript, all 298 branches, fetched 2026-12-06 ~2:50 PM ET.
Searches were `git log --all -S` on the key names, `git merge-base --is-ancestor` of every branch matching
1brc|zero|flat|view|cursor|transduc|lane-m|binary|struct|eve against `claude/amazing-dijkstra-uj6ahi` (tip `daff5e76c4`)
and `main` (`c2b4803b58`), `git cherry` for cherry-picked landings, and `git grep` at both tips. eve: SeniorCareMarket/eve
(68 branches, main `068d85e16e`, release/eve-0.9.3.2 `b63e3f3c67`, 0.9.3.3, 0.9.3.4, release/eve-view-type
`07c8fea8a5`). johnmn3/atom.broker: 2,628 branches fetched; it has no `src/eve/bin.cljc`, `src/eve/view.cljc` or flat-io
root on main or on any branch (`git log --all --diff-filter=A`), so eve's binary and view work is in SeniorCareMarket/eve.
Commit times are in ET. VERIFIED means read from git in this pass. NOT VERIFIED means not run in this pass.

## 1. Summary table

| # | machinery | where it is built | gain measured there | valuescript tip | valuescript main | class |
|---|---|---|---|---|---|---|
| A | eve's flat value: FORMAT-V1 chunk, `eve.flat.*`, the flat sister | eve: release/eve-0.9.3.2 and main (flat-io contract `3b656fea20`, Nov 17 12:24 AM) | — | vendored; records `eve.flat.chunk`, `eve.flat.sister`, `eve.flat-io` minted (`915a4c842e`, Dec 4 9:36 PM) | same | built and wired for VS, VERIFIED by git. Whether `eve/deftype` emits a flat type on VS was never re-proven after lane M's verdict (row I). NOT VERIFIED |
| B | **the view: deftype's third kind** (`Type__View`, eve.view `ViewMap`/`ViewVec`/`ViewSet`, a reduce in place under the read's pin) | eve **main**: `1b7440c805` (Dec 1 3:14 PM), the goose pass `a9aec230fe`/`8f64f52672` (5:40 PM; reverted `d3494c2bfa` 8:40 PM, revert undone `c6cbc559d6` 8:48 PM), the receipt `14d697a9f2` | JVM, `eve.perf-view`: view-vec-transduce 1,306,640 → 108,093 ns/op and 2,741,522 → 296,717 B/op; construction outside a swap 16,100 ns / 30 KB → 64-113 ns / 144 B (`639a709feb`); jank 2.3-2.8 ms → 5-7 µs; ClojureScript 100-160 µs → 0.5-0.7 µs | **absent**: `git grep __View vendor/eve` finds 0; vendor is eve `1256010` (Nov 25) plus patches | absent | **built, but not wired for VS.** eve's own note: "ValueScript's `view-type` was written and never run … so it is left out and `adapters/types/vs` is byte for byte main's" (eve main `doc/view-kind-STATUS.md:51-52`; `1b7440c805`: "Not given one: beam, dart, letgo, squint and vs — unchanged"). Its staging into valuescript, `perfc/view-spike` (33 commits, last `4f6efae11e` Dec 1 3:22 PM), was **never merged** |
| C | eve.bin: a binary is a view of its 0x28 run where it lies (chunk or slab block, offset, length, pin) | eve `5fdfbb8576` (Nov 24 4:04 PM) on `c7-eve-on-main`, `amazing-dijkstra-uj6ahi`, `perfb/eve-line-view` and others | JVM: 59 tests, 10,461 assertions, 0 failures. The disk-atom row reads a view. No timing | vendored (`77fe1dc9e7` Nov 24 2:57 PM, `45bd7dbe33` Nov 25 5:03 PM); record `eve.bin` minted | vendored | built and wired on VS. **Not in eve main or any eve release branch** (`merge-base --is-ancestor` false; no `src/eve/bin.cljc` on main, 0.9.3.2, 0.9.3.3, 0.9.3.4 or eve-view-type). So it exists only in valuescript's vendored eve and eve side branches |
| D | the flat-io chunk as a view (VS root: a chunk IS a B1 binary, reads in place) | eve `adapters/flat-io/vs` (in eve main and release/eve-0.9.3.2); valuescript vendor `77fe1dc9e7` | conformance 112/112 rows (flat_io.vs:19-25). No timing | present: reads in place, `u8` = `binary-ubyte` (flat_io.vs:45) | present | built and wired, **reads only**. The writer, `utf8` and `tuple`/`col` copy (§3) |
| E | B1 reads in place at an offset (`rt-bin-ubyte`, the crypto rows reading @24, `rt-bin-sub` one copy) | `f72b98d53d` (B1, Nov 24 12:38 AM), program_runtime.vs:93995-94023 | — | present | present | built. A **view arm** (`[CID][count][VIEW mark @20][addr @24]`, binary-native.md:850-852) was **never built**: `-S'bin_data'` and `-S'rt-bin-view'` return nothing on all 298 branches |
| F | VS's in-flight view (U4: a record's fields as locals, `(:f r)` read in place) | `perfc/view-type` (`9751edf0cf` Dec 1 10:21 AM … `22a5eaef04` 2:15 PM) | record-field 992-1,023 → 1.0-2.3 ns; record-new 12,700-13,300 → 1.1-1.9 ns (`70cf285f01`); scoreboard geomean VS/JVM ×16.1 → ×7.9 (`579f4fce0f`) | merged; in the shipped pair's source `c3e865e49c` (pair `d551488e`, `1d182492af` Dec 5 4:08 PM) | merged | built and merged, VERIFIED by ancestry. Not re-timed on this pair. NOT VERIFIED |
| G | the view door (the view through a let and across a call) and P4b's in-frame view (`dvw_*`) | `perfc/view-door-land` `f5683fe18e` (Dec 1 8:32 PM); `perfc/p4b-call-views` `19d7284bee` (Nov 30 11:36 AM) | view_door_test 54/54, its loops at 2 allocations; hof-call 1,312-1,399 → 1.7 ns, protocol-mono 2,258-3,005 → 1.6-3.3 ns | merged, in the shipped pair (131 `dvw_` sites in program_runtime.vs) | merged | built and merged, for records and literals, **not bytes** |
| H | VS's at-rest view (a record read in place over its persistent layout) | `perfc/view-rest` (11 commits, `9e50a778aa` Dec 1 9:50 AM … `a38ef97381` 12:13 PM) | a regression, 1,025 → 2,474 ns with one more allocation per read (`b6865bee65`). Then "never emitted in three pairs because THE INLINER replaced its small fallback defn" (`a38ef97381`) | absent | absent | built on a side branch, **parked and never merged** |
| I | VS flat values via eve (lane M) | `lane-m/vs-flat-analysis` (42 commits), `lane-m/vs-flat-validation` (9) | none. Its own correction: "the flat numbers are a hand-written stand-in, not Eve's flat; Eve's flat did not load on VS here and nothing was made faster" (`31e533a327`, Nov 16 3:49 AM) | absent (the struct-value fix `lane-m/vs-struct-value` `03afb74047` is merged) | same | side branch, never merged. Verdict `4defca7ca0` (Nov 16 6:40 PM): "flat values in VS are blocked at the first user macro" |
| J | cursors over sources (TATWD §5.2: every source reduces itself and offers a cursor). Vector cursor and doseq cursor stack | `perfc/doseq-cursor` `9af898bfec` (Dec 1 8:49 AM); vec-cursor `b118c0438b` (Dec 1 3:08 AM) | (reduce + 0 v) 1,351-1,644 → 22-24 ns per element on one thread (receipt `2822e01df1`, its only unmerged commit) | merged (`vec_cursor_test`, `doseq_cursor_test`, `seq_cursor_test` present) | merged | built and merged, **over persistent vectors and seqs, not over bytes** |
| K | the line view (`line-seq` as a view over a line cursor) | `perfb/line-view` `5bd2c466a2` (Nov 26 1:06 PM) | none recorded; "flip refused at its pin" (PERF-SCOREBOARD.md:117) | absent | absent | side branch, never merged |
| L | B2's first unit: records parsed as offsets into the record bytes | `binary-finish` `862c501da1` (Nov 26 8:33 AM) and 10 more | the parse phase −9.0 s at `records check` (`9211db4d61`) | absent (`field1-range` and `parse-module-at` are not in toolchain/records.vs; `git cherry` shows all 11 commits unlanded) | absent | side branch, never merged |
| M | zero-heap, the Goose ownership method (an owned accumulator updated in place) | `grok/zero-heap-z` (merged); `grok/zero-heap` `336c754d6c` (Nov 24 11:43 AM) and its pause report | the landed builder `666b24d8`; battery 17/26 against 18/26 on the control (`0e7a19035a`) | `-z` merged | `-z` merged | the owned seed was built and merged. Data stacks were not built ("need a ruling under memory-model rule 12", PERF-SCOREBOARD.md:131) |
| N | VS 1BRC programs (hand-written allocationless folds over mmap'd bytes) | `1brc` (merged, `5e76f093be` Nov 20 12:55 AM) | see `valuescript@ebbdac9e7:bench/1brc/` | **deleted** with `bench/` by `6ab54c779e` (Dec 4 5:02 PM, "Top-level cleanup (1/2)"; history at `ebbdac9e7`). Only "the 1BRC program the mesh tests import" moved | deleted (same commit) | merged, then removed from the tree at `6ab54c779e`. A benchmark-tree deletion, not a runtime path |

## 2. Present on the branch and on main

Everything in rows A, C, D, E, F, G, J and M is present on both `claude/amazing-dijkstra-uj6ahi` and `main`, VERIFIED by
`cat-file`/`git grep` at both tips: vendor `eve/bin.cljc` y/y, flat-io VS root y/y, `records/eve.bin` y/y, `rt-bin-sub`
y/y, `view_door_test` y/y. Rows B, H, I, K and L are absent from both. Row N is gone from both since `6ab54c779e`.

No zero-copy byte path was found that existed upstream of this branch and was later removed or bypassed by a commit.
**Row N** is the one removal (benchmarks). **Row B** is the one gap where the machinery exists and VS was left out on
purpose. The quadratic byte paths below were each new code with no view arm, not a regression from a view.

## 3. Today's byte paths: why each does not take the view path

| path | file:line (tip) | what it does | made so by | class |
|---|---|---|---|---|
| eve.net.bytes: an int vector | vendor/eve/src/eve/net/bytes.cljc:2-9 (the docstring: "Byte vectors (vectors of 0..255) — the one binary form eve.net's portable core reads and writes"), :151 `slice` = `(subvec (vec bs) …)` | every net byte is a boxed int in a persistent vector; slice and join build vectors | eve `82c4381bae` (E3, Oct 27 10:59 PM ET), a month before eve.bin. eve.bin (`5fdfbb8576`) never re-pointed it. In valuescript, `d62349d690` (Dec 4 9:36 PM: "eve.encoding's b64->bytes and hex->bytes return byte values, as eve.net.bytes holds them") and `27d5b89084` (same minute: "binary takes a sequential of byte values") adapted the VS edges to the int vector by copying, instead of moving net.bytes onto eve.bin | built but not wired: eve.bin exists, and net.bytes was never plugged into it |
| `byte-array`: an rt-arr emulation | core.vs:22000 `(prog-h-arr-1 1 x)`; an element is an 8-byte raw slot (`acc_rawk`, program_runtime.vs:29890-29897) or a 4-byte value slot, never one byte | eve.encoding's `make-bytes` is `(byte-array n)` (encoding.vs:176), so every eve codec scratch buffer, flat-io writer and eve.bin host edge on VS is 8× wide and cannot be viewed as bytes | there since the seed import `040cea4ba5` (Nov 14 7:47 PM, "vs/ tree from atom.broker release/vs") | never built (no byte-wide array) |
| `prog-h-arr-bytes-str` (byte-array → binary) | core.vs:13427-13430: one `rt-bytes` of the growing accumulator per element, **quadratic** | `(binary arr)` and every byte-array piece of `binary` | written in the spike `e3871956dd` (`spike/binary-native`, Nov 23 11:39 AM) and carried into B1 `f72b98d53d` (Nov 24 12:38 AM). Widened to sequentials by `27d5b89084` (Dec 4 9:36 PM) | never built otherwise. No builder row exists to fill a binary in place (`bin_new` is port-internal, program_runtime.vs:93934) |
| `binary` with 2+ pieces | core.vs:13443-13450 (`prog--binary--2/3/&`): a copy of each piece to a string, then `rt-bytes` folds left, then `rt-bin-of` copies again | appends recopy the growing body | B1 `f72b98d53d` | never built otherwise. There is no rope or binary concat row |
| the toolchain wasm reader | src/vs/toolchain/wasm.vs:7, :28, :37, :45, :72 (29 `.charCodeAt` sites) | reads a module's bytes **in place** through the legacy byte-string view (a string read by byte), with no copy | never moved to the binary (B6 not started). `vs.toolchain.bytes` and `vs.toolchain.wasm` are in the committed front seed (src/vs/main/front.sources:16 and the wasm.vs line), so moving them needs a seed re-mint | already in-place reads, but over byte strings rather than B1 binaries. Not a copy problem |
| the flat-io chunk | vendor/eve/adapters/flat-io/vs/src/eve/flat_io.vs:45 `u8` = `binary-ubyte` (a view); :146-157 the writer is a growable `byte-array`; :198-203 `buf-chunk` = `arraycopy` into a fresh `byte-array` and then `(binary out)` → `prog-h-arr-bytes-str` (quadratic); :93-97 `utf8` copies into a byte-array; :225-228 `tuple`/`col` build persistent vectors ("a view is later work", :14) | reads are views. **Every chunk written on VS goes through the quadratic handoff** | the VS root as vendored `77fe1dc9e7` / `45bd7dbe33` (`(binary out)` added there, `-S` VERIFIED) | reads: built and wired. Writer: never built as a binary builder |
| eve.bin's host edge on VS | vendor/eve/src/eve/bin.cljc:113-117 (`host-bytes-type` = `(type (enc/make-bytes 0))`, a byte-array), :125-137 `->bytes` (a VS chunk is read byte by byte into a new byte-array), :139-143 `of-bytes` (one copy) | a binary crossing to "host bytes" on VS becomes an 8×-wide int array | eve `5fdfbb8576` (Nov 24 4:04 PM): host bytes on VS are still eve.encoding's byte-array | built, with a VS plug that copies. VS's host bytes should be B1 binaries (binary-native.md §7.1.2), but eve.encoding was never changed to make that true |

## 4. Classification

- **Never built:** a B1 view arm or slice-as-view (row E's arm); a byte-wide `byte-array`; a binary builder row that
  fills in place and freezes; a binary rope or concat row; any non-quadratic `binary` of a byte-array.
- **Built on a side branch and never merged:** the at-rest view `perfc/view-rest` (parked on a measured regression and
  an inliner interaction); B2's records-as-offsets `binary-finish` (−9.0 s parse); the line view `perfb/line-view`;
  lane M's flat analysis and validation (blocked at user macros, 2026-11-16); the eve view-kind staging
  `perfc/view-spike`; the zero-heap pause report.
- **Merged, then removed or regressed:** only `bench/1brc` and the rest of `bench/`, deleted at `6ab54c779e` (Dec 4 5:02 PM)
  with history kept at `ebbdac9e7`. No runtime zero-copy path was found removed or bypassed.
- **Built but not wired for VS:** eve's view kind (eve main `1b7440c805`, the JVM ~12× transduce, construction ~150-250×)
  with VS explicitly left out and never vendored; eve.bin (wired, but its host edge on VS is the byte-array, so it copies
  byte by byte); eve.net.bytes (int vectors, never plugged into eve.bin); eve.bin itself, which is absent from every eve
  release and from eve main (side branches only).

## 5. Not done in this pass

No timing was re-run on the shipped pair (rows F, G and J are taken from their own receipts). It was not checked
whether `eve/deftype` expands on today's VS (row A/I), and no `vs run` of the quadratic `buf-chunk` path was made: its
cost is inferred from core.vs:13427-13430, NOT VERIFIED by measurement. A scratch probe for those numbers is written
(`/workspace/image-runner-spike/vs-bin-scratch/zc/zc_probe.vs`) and has not been run.
