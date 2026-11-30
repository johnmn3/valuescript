# fast-lines — item 2: reading lines from a file (PROGRESS, paused 2026-11-24 ~12:50 PM ET)

Branch `grok/fast-lines`, cut from `4be2616de` (the 1brc tip). Source-only commits. Nothing minted, linked or
landed: every change is in a language namespace compiled from source with each program (`src/java/io/*.vs`,
`src/vs/interop.vs`; none of them is in `records/`), so the builder in use is pair 13's, unchanged:
builder ef7d4a5d14613bb0, core b8c971fb42844798, kernel 533eb89131d4cc57, runtime 7173432cf1c34fae
(`w13/pair13-delta/pair7`, copied as the build tree `fastlines/tree`).

## What was measured first (baseline, pair 13 builder, box, 1 worker)

| probe (file)                                                    | per line                                   | load1 | gate   |
| --------------------------------------------------------------- | ------------------------------------------ | ----- | ------ |
| `lc_split2` slurp + split-lines + reduce, 500k-line CSV `g500k` | count 734 ms, sum 1,316 ms (≈1.5 + 2.6 µs) | 2.98  | passed |
| `lc_lseq2` `(line-seq (io/reader f))`, 5k lines `g5k`           | count 3,979 ms, sum 3,959 ms (≈796 µs)     | 2.87  | passed |
| `lc_rl` `.readLine` loop, `g5k`                                 | 3,837 ms (≈767 µs)                         | 2.96  | passed |
| `lc_lseq` (older shape) 500k lines                              | > 300 s, killed                            | 2.46  | passed |

Phase probes (`lc_phase`, `lc_phase2`, load1 2.94 gate passed) showed that slurp + split-lines already had no
substring per line: split-lines is the LineView (O(1), a line made only when read) and slurp is one path read
(26 ms for 11.6 MB). Over it the per-line cost is the generic step, not the string: `(reduce (fn [a l] (inc a)) 0
lines)` 876 ms per 500k lines, the same as over `(range n)` (948 ms) or a vector of ints (760 ms); a bare
`loop`/`recur` of 500k is 234 ms (≈470 ns an iteration). subs + last-index-of + parse-long add ≈0.85 µs a line.
That generic cost is items 1/3/4's (fused reduce, no per-row vector, no heap), not this item's.

The reader path was the real gap: 400–500× slower than slurp + split-lines, because java.io.FileInputStream read the
whole file at construction (so no file past 4 GiB could stream), InputStreamReader turned every byte into a code
point vector through a per-byte UTF-8 decoder, BufferedReader kept a vector of code points, and line-seq made one
by-name `invoke` (a string concat + lookup) per line.

## Design (landed in source)

- **FileInputStream** opens a regular file (`wasi/open`, filetype 4) and streams it, one `wasi/fd-read` of ≤64 KB a
  read; the descriptor's position is the host's (64-bit) and the size is `wasi/file-size` (i64). The old whole-file
  read stays for builders without file arms and for anything that does not open as a regular file.
- **BufferedInputStream** gets the JDK's read1 bypass (a read of at least its buffer, unmarked, buffer used up, goes
  to the wrapped stream), so the 64 KB chunk reaches the reader whole.
- **InputStreamReader** answers `-readText`: an all-ASCII UTF-8 chunk is its own text (the leaf's index word,
  classified natively by `vs.core/char-count`, read by `rt-text-ascii-base`); any other chunk goes through the exact
  JDK decoder, so malformed input is replaced as before.
- **BufferedReader** keeps a text buffer (`:tb`/`:tp`, byte positions, `rt-str-find` / `rt-ssub`): readLine is one
  native search and one slice a line. `-readLines` answers every whole line in the buffer as one `split-lines` view
  (no string until read) when no lone `\r` is among them. Every other method (read, skip, ready, mark, reset, close)
  first spills the buffer back into the JDK code-point state, so each keeps the JDK algorithm exactly.
  LineNumberReader inherits the fast readLine through `br/-read-line` and keeps its own line counting.
- **vs.interop/line-seq** finds `-readLines` once per reader and chains the batches with `chunk-cons`.
  No literal-shape matching anywhere: this is the runtime path every `io/reader`, `FileReader`, `Files/newBufferedReader`,
  `.readLine`, `line-seq` and `.lines` takes.

Allocations per line: readLine and line-seq make one string per line (the line itself, by `rt-ssub`) and nothing else
per line; per 64 KB chunk there is one chunk string, one state-map update, one region slice and one LineView. Before:
a code-point vector entry per character, a `from-code-points` string build per line and a by-name dispatch per line.

## Correctness (all matching; re-run 12:44–12:48 PM ET on the final source, BufferedInputStream bypass included)

- `lsprobe` on a UTF-8 file and on one with a malformed byte, a CRLF, a lone CR, an empty line and no final newline:
  line-seq, readLine, mixed `.readLine`/`.read`/line-seq and slurp-of-reader print byte-identical output to the
  pair 13 builder's.
- `lsedge` on a 295 KB ASCII file (8,574 lines: CRLF, lone CR, runs of empty lines, a 150,000-byte line spanning
  chunks, no final newline): line-seq and readLine both equal the reference split (`cmp` clean).

## Measured after (box, 1 worker)

| probe                                                                  | result                                                                                   | load1   | gate                    |
| ---------------------------------------------------------------------- | ---------------------------------------------------------------------------------------- | ------- | ----------------------- |
| `lc_lseq2` g500k (before the chunk-cons and BufferedInputStream fixes) | count 6,832 ms, sum 8,438 ms (13.7 / 16.9 µs a line, vs ≈796 before: ≈58×), output equal | 2.98    | passed                  |
| `seqp`/`seqp2` (shape diagnostics only, not results)                   | concat walk ≈7 µs/line; chunk-cons count 2.6, reduce 4.4 µs/line                         | 4.6–7.6 | not passed (diagnostic) |

The final configuration (chunk-cons + BufferedInputStream bypass) has NOT been benchmarked behind the calm gate: the
box stayed at load1 4–11 from 12:13 PM ET on (sibling lanes), and the lane paused at 12:44 PM ET. No number for it is
claimed here.

## What is left

1. Re-run `bench2.sh` behind the gate (load1 < 3): `lc_lseq2`, `lc_rl`, `lc_split2` on `g500k`/`g5m`, and the
   plain `specs/fold-fix/probes/vanilla_stream.vs` at 1 worker on m5 (built as `vans_fl`; compare output to cfast).
   vanilla_stream uses slurp + split-lines, which this branch does not change.
2. The >4 GiB proof: `probes/lc4g.vs` over a sparse 4,700,000,027-byte file (skip past 4 GiB, then line-seq of the
   tail). Built, not run (the sparse file was deleted at pause).
3. Non-ASCII UTF-8 chunks still take the per-byte exact decoder (correct, slow). A native UTF-8 validity row
   (program_runtime, needs the kernel/runtime re-encode and a land) would make them the same as ASCII.
4. Lone-`\r` files fall back to one readLine a line (still the fast text path, but no batch).
5. Per line, the remaining cost is the generic seq/reduce step (≈1.5–4 µs), items 1/3/4's work.

## Ported to grok/fast-lines-z (2026-11-24, on claude/zealous-lamport-t99phl @ 6d7de39c9f)

- Both lane commits cherry-picked. One conflict: BufferedReader.vs — the tip's `str` alias and its
  `(dm ...)` method wrappers kept; the lane's `-readLines` registration added; the lane's one
  `cstr/split-lines` call renamed to the tip's alias.
- 1brc commit 3d618aad00 (64-bit file size/offset) was NOT carried: its core.vs half (fr-u64, built by
  *256 + byte, never the ToInt32 shift rows) is already on the integration tip, and its analyzer half
  lived in the ROW template text the tip deleted. The >4 GiB item below proceeds on the tip as-is.
- c6c2362dd0 (stale vans.threads.wasm) touches only the 1brc Mac bar-runner script; no lane source
  needs it. Flagged to stream 1 rather than carried.

## -z status (2026-11-24, 2:28 PM ET)

These commits sit on top of b7f000d6005, the other port of this lane (its `-scan-batch` is kept):

- `vs.interop` is back to the tip's source. vs.interop is minted on this branch, so a changed `line-seq` makes the
  Java prelude's records stale. Every compile against b7f000d6005 logs "the Java prelude's records make no stream
  (rc 1) … RECORDS-EVESTREAM-STALE vs.interop/line-seq", even though the compile still exits 0. The batched
  line-seq, with lane D2's text-mode guard, is held as `patches/line-seq-batch-interop.patch` for stream 1's mint.
  Until that mint lands, `line-seq` reads through `readLine`, and `-readLines` is reached only by a direct call.
- `StringReader.readText` hands the text buffer whole runs of text. CRLF file readers drop from 227,332 to about
  21,000 B/line.
- The BufferedReader native run: readLine over the buffer's whole lines with no lone `\r` is vs.core's
  `prog-h-read-line` on a StringReader stream. `-readLines` splits CRLF text with split-lines and gives lone-`\r`
  text to `-scan-batch`. The last lone `\r` and the last `\n` are found once per buffer, so a tail of lone-`\r`
  lines costs no backward search per line.

Allocations, B/line (vs.memstat: the 2,000-line run less the 1,000-line run, over 1,000; load does not change them):

| shape           |    LF |  CRLF | U8-LF | before (LF / CRLF) |
| --------------- | ----: | ----: | ----: | -----------------: |
| file-readLine   | 3,126 | 5,778 | 3,132 |    3,126 / 227,332 |
| file-line-seq   | 5,877 | 7,826 | 5,288 |    5,877 / 229,446 |
| stream-readLine | 5,709 | 5,711 | 5,719 |    17,430 / 20,749 |
| stream-line-seq | 7,659 | 7,739 | 7,748 |    19,438 / 22,734 |

Correctness:

- 18 of 18 cases match a JDK-readLine split: {edge, edge8 (2.4 MB, lone `\r` tail), crlf8 (1.4 MB, CRLF and LF,
  non-ASCII, runs of empty lines)} × {line-seq, readLine, -readLines} × {file, stream}.
- lsprobe u8 and bad8 give the same output as before.
- Non-1BRC probes: lc_lseq2 and lc_rl (CSV sum, 500k lines) give 2,501,220,765 exactly. wcu (a word count over 200k
  UTF-8 lines, mixed CRLF and LF) gives lines and words exactly, and line-seq equals readLine.
- On this pair `count` is code points (`(count "😀")` is 1), so wcu's units come out at 4,172,581, not the UTF-16
  4,261,515. slurp plus split-lines gives the same 4,172,581, so this is the tip's B1, not the readers.
- vanilla_stream, VS_ROW unset and VS_F6=0: v500k 773f5fbb37a4 and m5 e4acf2a9d716 at 1 and 4 workers, equal to
  cfast.
- > 4 GiB: a sparse 4,700,000,029-byte file. available 2147483647, skip 4,700,000,000, and the 3 tail lines are
  > exact ("tail-1;héllo" after CRLF, "tail-2" after a lone CR, "tail-3"). The run took 78 s at load1 5.8, and the
  > file was deleted afterwards.

No timing in this section passed the calm gate: load1 stayed 4–11 from 1:30 to 2:28 PM ET. Non-ASCII decoding is
open: it needs a runtime row, see LANDING-utf8.md.

## -z verification on J (2026-11-24, successor seat) — branch @ 65a4d131eefa

J (j.slaa.us, 4 cores) cloned the branch fresh; the local box was under its exec write fault and its big-job
lock, and the 17:05 ET rulings sent big jobs to J and made timing rows best-effort with load1 recorded
(J load1 3.3–4.4 during the rows — informational, not calm). Logs: lines/seq1-j.log, seq2-j.log, discrim-j.log
in the lane home (~/workspace/1brc-z/lines). Toolchain note: every build needs WABT 1.0.39 first on PATH
(transform.py's wasm2wat rejects opcode 0x1f under 1.0.36); with it, all builds below are rc=0.

Correctness, lane vs integration-tip base (the 5 lane files swapped to 6d7de39c9f sources, same probes,
same data, byte-compare): lsprobe on u8 / bad8 / cronly / crlf — SAME; lsedge on edge.txt, modes ls and
rl — SAME. All 7 lane builds and both base builds rc=0.

Timing rows, 1 worker, in-program ms (sums exact wherever the run completed):

| probe     | data  | result                                         | µs/line     |
| --------- | ----- | ---------------------------------------------- | ----------- |
| lc_lseq2  | g500k | count-ms 33,626 · sum-ms 46,187                | 67.3 / 92.4 |
| lc_rl     | g500k | ms 23,849                                      | 47.7        |
| lc_split2 | g500k | count-ms 1,035 · sum-ms 1,788                  | 2.1 / 3.6   |
| lc_lseq2  | g5m   | TRAP rc=134 at wall 234 s (wasm `unreachable`) | —           |
| lc_rl     | g5m   | ms 296,160                                     | 59.2        |
| lc_split2 | g5m   | count-ms 17,270 · sum-ms 28,881                | 3.5 / 5.8   |

The reader rows sit at general-path cost on this tip, not the engaged cost the old lineage measured —
consistent with the perf-eval finding that readLine's text-buffer path does not engage here (allocations
at the base builder's level); the why is the main-perf lane's, not this lane's. The slurp+split-lines
control (lc_split2) is unchanged, as expected.

Two failures, both attributed by discriminator runs on J (discrim-j.log):

- lc_rl and lc_lseq2 over edge.txt throw a NullPointerException (lane: forms 464/466) — and the tip-base
  builds of the same probes throw the SAME NPE on the same file (base: forms 443/445). Pre-existing tip
  behaviour on this CR-mixed, 150,000-byte-line corpus, NOT a lane regression; lsedge over the same file
  is byte-identical lane vs base (above). The edge NPE rows must not be cited against the lane.
- vanilla_stream on NK1 m5, J-built: RUN-TRIP form 3, IllegalArgumentException "Expected string, got
  nil", in 2.3 s; a rerun with TMPDIR=/tmp set throws identically, so TMPDIR is not the discriminator.
  The same branch's vanilla is proven = cfast at 1w/4w in the -z status above (other box); the J failure
  is a vehicle/build artifact unattributed beyond that, and it is not a reader path. Evidence preserved
  in runs/vanilla-tmpdir.{out,err} on J.

lc4g on J: rc=0 — available 2147483647, skipped 4,699,999,900, tail-lines 4 ("tail-one" "tail-two"
"tail-three" + the unterminated "tail-four-no-newline"), over the sparse 4,699,999,950-byte file.
Corroborates the >4 GiB proof in the -z status above.

## Museum claim (2026-11-24, measurement policy t90u)

The bar is the shape museum (bench/museum, catalog specs/museum/README.md): on one builder, with this lane's switch on
and off (`bench/museum/run.sh <tree> --sets lanes --workers "1 4"`), the claimed categories' allocation counts fall, no
other category's count rises, and every probe's hash matches refs.tsv. Times are information only (with load1).
Vanilla is brc_plain, one exhibit; the 113 / 30 ns/row targets are retired.

Claimed: **c02** disk → disk (FL line reading), **c03** disk → socket (FL), **c14** Rosetta text (FL). FL has no
switch: on/off is this tree's java.io (on) against the integration tip's java.io (off), the same builder, the claimed
probes only.

Next gap claim: **c21 throwaway per-event lines**. Analysis: write-through string building, a linear string builder
whose single-use result is appended straight into the writer / socket buffer, so no line object exists; the read
side's batched buffer is the mirror of it.

## Native UTF-8 row on grok/fast-lines-z (2026-11-29/30 ET)

`vs.core/rt-utf8-valid-end` is now a program-runtime row (landed locally as builder
`8a57b3351de3d62f`, core `262566b6d5a96b27`, off-tree at
`/workspace/1brc-z/work-brc2/link/land`; kernel encode parity 3105/3105, speed gate
0.95 PASS). Callers compare the row to `vs.core/rt-strlen` (byte length), not
`count` (code points on this tip). Valid UTF-8 is the string; incomplete / overlong /
surrogate / >U+10FFFF units fall through to the existing REPLACE decoder.

Verification (this box, `VALUESCRIPT_PATH`=that land, `VS_ENGINE=wasmtime`, data under
the worktree preopen). Merge of `origin/claude/zealous-lamport-t99phl` is under the
lane tip as `d47b10d8e4` (sources only afterwards):

- Native row check: 18/18 (valid mixed text equals the literal; incomplete sequences
  stop at the first cut-off byte; overlongs, surrogates, bytes above U+10FFFF, and
  bad starts stop at 0).
- lsprobe u8 / bad8: line-seq equals readLine (u8: "héllo wörld", "日本語 😀", CRLF / lone
  CR / empty / no final newline; bad8: malformed units become U+FFFD).
- lsedge, 6 modes (ls / rl / rls × file / stream) on `edge.txt` (CRLF, lone CR, empty
  lines, a 150,000-byte line, no final newline): all six byte-identical, sha12
  `48f7d64d9501`, 7 lines, matching a JDK-style split of this file.
- lc4g over the sparse 4,700,000,028-byte file: available 2147483647, skipped
  4,700,000,000, tail-lines 3 ("tail-1;héllo" "tail-2" "tail-3").
- wcu-plain (line-seq vs readLine, no `str/trim`) over 200k mixed-CRLF UTF-8 lines:
  200,000 = 200,000. The stock `wcu.vs` still trips `ClassCastException` "not a
  character" inside `clojure.string/trim`; the same throw happens on the literal
  `"héllo😀 world 0 café"` (blank? passes, trim fails). That is a trim / char path
  on this tip, not the reader — line-seq and readLine already agree.
- Tests: `line_view_test` 78/0, `pkt_a6b_java_io_test` 26/0; `VS-TEST: files=2 pass=2
  fail=0 walled=0`.
- vanilla_stream, `VS_ROW` unset, `VS_F6=0`, equals cfast at 1w and 4w:
  v500k sha12 `5876a4408aec`, m5 sha12 `1574a5dda1af`. fold-ms (informational,
  load1 6.1–6.8): v500k 3969 / 2470; m5 37476 / 19011.
- Reader timings on g500k / g5m (informational; load1 9.4–11.4, not the 3.3–3.8 calm
  window): lc_lseq2 g500k count-ms 3363 · sum-ms 3330 (6.7 µs/line), sum 2,499,750,000;
  lc_rl g500k 10759 ms (count+sum in one loop); lc_split2 g500k count-ms 712 · sum-ms
  1244; lc_split2 g5m count-ms 7566 · sum-ms 13612, 5,000,000 lines, sum 24,997,500,000.
  All three g500k probes agree on the sum.

Nothing here is landed on stream 1. The row needs that kernel/runtime re-encode to
be in the published builder.

