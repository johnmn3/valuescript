# FOLD-FIX STATUS — the W8 firing defect and the fold walk (append-only, newest last)

Seat: cloud session box (4 cores, 15 GB, Intel Xeon 2.10 GHz; `core.vs` mints in 232 s here against the ledger's
234.5 s, so this box is the ledger's class). Times are US Eastern. Every line below is "verified here" unless tagged.

Provenance: branch `claude/upbeat-fermi-4xc6x4` = `lane-m/1brc-landing-specs` @ 22989a3fa4 + this directory.
Tools on the PATH: wasmtime 45.0.1, wabt 1.0.39, node v22.23.4, python 3, cc. Builder of the staged trees: c0ed2a399106.

## 2026-11-14 05:17 AM ET — the handoff's dev image reproduced, byte for byte

`specs/fold-fix/scripts/stage1-overlay-mint.sh` + `stage2-link-embed.sh` (run-j.sh's steps, on this box, over the
specs head with `specs/impl-tests` overlaid):

- mint of the five compiler files: rc 0, 922 s, `RECORDS-CHECK: definitions 5530 · stale 0 · doubled 0`.
- `:redef` link: `byform VALID: 16589130 B sha 9fe98806b43f3304` — the handoff's image, same bytes.
- `(ns probe-a) (defn plain [n] (reduce + 0 (range n)))` in THE SESSION: `E vs.core/cons-cell`, 10 ms.

## 2026-11-14 05:27 AM ET — ROOT CAUSE: two emit fns past the compiler's fixed-parameter limit

The walk's `f6-direct-emit` took NINE params and `f6-apar-emit` TWELVE. The compiler re-frames a defn past eight
params as six plus a rest, and inside the compiler image every call of one packs its tail through a by-name `cons`
no member serves. The rule is written in the tree: macros.vs, `-agg-extract-3`, "AT MOST 7 FIXED PARAMS (2026-11-09)".

Direct witness (probe `probes/d_arity.vs`, dev image 9fe98806b43f3304, `in-ns 'vs.analyzer`):

| defn                               | call        | answer                |
| ---------------------------------- | ----------- | --------------------- |
| `(defn zz7 [a b c d e f g] …)`     | from a defn | `8`                   |
| `(defn zz8 [a b c d e f g h] …)`   | from a defn | `9`                   |
| `(defn zz9 [a b c d e f g h i] …)` | from a defn | `E vs.core/cons-cell` |

Every program holding a 4-form `(reduce f init coll)` reaches `f6-direct-walk`'s call of `f6-direct-emit`, so every
such program failed to compile on that row. This is the handoff's §4 signature 1 (the "fast compile ERROR naming
vs.core/cons-cell"); signature 2 (the trap on chain sites) is the same call reached with other arguments.

Corrections to the handoff, each with its discriminator:

- "the breaking code … walks forms by index everywhere. No culprit line has been spotted by reading" — the culprit
  is not a seq walk. It is the arity of two defns (probe table above).
- Ablations "nowrap" and "nosubst" could not have moved the failure: neither changes an emit fn's arity.
- `vs.macros/inferPurity` answers a FUNCTION here, never "pure" (`probes/d_arity.vs`: `p=#object[fn]`), so
  `f6-apar-stage?` (which tested `(= (inferPurity step nil) "pure")`) was false for every step: the auto-par pass
  as written could not have classified one chain even with the arity fixed.
- The dev image is not a vehicle for RUNNING a program's collections: `(count (vec (range 5)))` in THE SESSION
  answers `IllegalStateException: page … is not resident` and `(def a (vec (list 1 2 3)))` reads back as a function
  (`probes/t_def1.vs`; with and without the `lazy` word). The image carries the impl records over the SHIPPED
  kernel and ports, and its link reported `2 UNRESOLVED` callees. It compiles; values need the pair.

## 2026-11-14 05:40 AM ET — the fix, in source (not yet on a pair)

`apply_fix.py <vs-root>` splices three fragments (idempotent, anchor-checked):

- `analyzer_f6.vs` → analyzer.vs, the F6 DIRECT region. One context vector `cx` instead of nine/twelve params;
  THE SYMBOL CHECK (`f1-core-head?`) for every head; F1's purity gate for the let reorganisation; a form the
  walk does not change keeps its own object. Arms:
  - **A** `(reduce rf init (pmap chunk-fn (partition-all n src)))`, rf and chunk-fn unit defns → the fold engine
    over the partitions, combined in chunk order from init. No algebra is assumed of rf.
  - **A'** the same site whose `src` is `(def src (split-lines text))` → the chunks are LineRanges of n lines
    over the text's one leaf (`vs.core/prog-h-fold-line-chunks`): no line is made on the caller.
- `macros_aggloop.vs` → macros.vs, `-agg-loop` gains THE LINE ARM: a LineRange source is walked by byte offset
  (`line-range-eol` / `line-range-line`), ahead of the window, indexed and seq arms.
- `core_fold.vs` → core.vs: `prog-h-line-parts`, `prog-h-line-chunks`, `prog-h-fold-line-chunks`,
  `prog-h-fold-counted?`.

In THE SESSION (fix loaded by `scripts/sxfix.sh`): all 57 analyzer forms, both macros forms and the four core
defns compile with no error row, and `(defn s1-site [lines] (reduce merge-stats {} (pmap fold-chunk
(partition-all 64 lines))))` compiles in 0.13 s where it answered `E vs.core/cons-cell`.

## In flight

- The pair from the composed tree (`/home/user/wt-collate`, 38 of 38 manifest ASSERTs): kernel leg DONE in 321 s,
  `kernel.wasm` 2a4912a5e198658c — Landing C's kernel hash, K1 census `ks_lowered` present; port re-encode running;
  then mint (six files), link, land (`scripts/pair-build.sh`).
- Owed on the pair: fold_par_test, the session shapes as values, vanilla on the ladder against cfast's hash.

## 2026-11-14 05:50 AM ET — second defect: the walk's own rewrite marked a def `:twice-defined`

With the arity fixed the walk reached vanilla's site and still did not rewrite it. Measured in a live session of dev
image 9fe98806b43f3304 (the walk's context stashed in an atom; `probes/g_look.vs`): every check of arm A was true
except the chunk fn's unit def, whose `agg-defs` entry read

    3:fold-site-test/fold-chunk form-nil=true flags=[:twice-defined]

`agg-note-def!` noted the aggregation walk's OWN lowered form of `fold-chunk` as a second, different definition (the
rewritten def is analyzed again while the walk is busy), so the entry lost its form and every later reader of that
def refused it: the direct walk's chunk fn, and macros.vs `-agg-def-fold-p1?` (the seed gate's proof (b)) — which is
why a defn the aggregation walk had just lowered could never be a fold's chunk fn. `f1-note-def!` has carried the
guard for this since F1 (`f1-walk-q`); `agg-note-def!` did not.

Fix (`analyzer_note_guard.vs`, spliced by `apply_fix.py`): while the walk is busy, the form of the def being walked
is not re-noted. After it, same session, fresh namespace (`probes/t_sites2.vs`):

    14:fold-site-t2/fold-chunk form-nil=false flags=()

and the walk fires on both shapes (`probes/g_look.vs`, the rewritten forms printed from the compiler):

- `(defn s1-site [lines] (reduce merge-stats {} (pmap fold-chunk (partition-all 64 lines))))` → arm A, the engine
  over the partitions of a counted source, else the form as written.
- `(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all 64 lines))))` after `(def text (slurp …))`
  `(def lines (str/split-lines text))` → arm A', three identity caps (`lines__f6cap`, `text__f6cap`,
  `fold-chunk__f6cap`), chunks from `vs.core/prog-h-fold-line-chunks text n`.
- main's `vanilla_1brc.vs` unchanged but for its file name (`probes/t_vanilla1.vs`): every form compiles, and its
  `stats` line is rewritten to arm A' with `chunk-lines` as the chunk size.

The aggregation loop's LINE ARM is in `fold-chunk`'s lowered form once the private chain is session-defined
(`probes/g_chain.vs`: `-agg-try-site`, `-agg-walk`, `agg-walk-form` — an image's private callers bind their callee
at link, so re-sending `-agg-loop` alone changed nothing; that was the 05:40 entry's missing census row):

    (let [lp (vs.core/prog-h-line-parts s)] (if lp (let [lf … lhi … llim …] (loop [lpos …] (if (< lpos llim)
      (let [lle (vs.core/line-range-eol lf lpos lhi) x (vs.core/line-range-line lf lpos lle lhi)] … (recur (inc lle)))

## 2026-11-14 05:56 AM ET — the change list of the ONE pair build (frozen before the mint; rule 22)

Sources (sha256 of the composed tree's files, pinned in `scripts/pair-build.sh` preflight):

| file        | sha256 (16)      | carries                                                                                                          |
| ----------- | ---------------- | ---------------------------------------------------------------------------------------------------------------- |
| analyzer.vs | 9512d0bd9e9cc04d | the rebuilt F6 DIRECT region (arms A, A'; let reorganisation under F1's purity gate), `agg-note-def!`'s guard    |
| macros.vs   | ea763557729051e7 | `-agg-loop`'s line arm (`-agg-line-arm`)                                                                         |
| core.vs     | 9b510db37be7b969 | `prog-h-line-parts`, `prog-h-line-chunks`, `prog-h-fold-line-chunks`, `prog-h-fold-counted?`, `prog-h-fold-site` |

Two changes made after the 05:40 entry, both before the mint:

- `prog-h-fold-site` (new, core.vs): the site's engine. `prog-h-fold-slices`' units under REDUCE's combine — every
  partial handed to rf as the value it is, an rf answer that is reduced stops the walk and is unwrapped. The landed
  engine's combine is fold's (it unwraps a reduced PARTIAL and never tests rf's answer), which is right for `fold`
  and not for `(reduce rf init (pmap …))`; `f6-reduced-scan` reads only the two defns' own text, so a `reduced`
  reached through a callee would have answered differently from the written form. The walk now emits this engine.
- `prog-h-fold-line-chunks` reads its chunk size by partition-all's own rule (`prog-h-lzcount`): the first body
  required `rt-int32?`, which a parsed or boxed long (vanilla's `(or (parse-long …) 250000)`) is not known to be.

Build: mint of six files (`macros analyzer core jit_wasm wasm/backend wasm/encode`, serial, builder c0ed2a399106) →
commit → link → land. Kernel leg and the three port re-encodes are done and stamped (05:38 AM ET). Consumers that
test it: `fold_par_test.vs`, the session shapes as values, main's `vanilla_1brc.vs` at 1 and 4 workers against
cfast's output hash.

## 2026-11-14 06:04 AM ET — the "before" rows: main's vanilla on the stock pair, this box

Recipe: `scripts/vladder.sh` (specs/ladder.sh's W1 recipe, one row at a time): `vs compile` → `transform.py` →
`vs-mesh --workers N -- <file> 250000 phases`; the answer (`{…}` + `stations=`) hashed against cfast's on the same
file. Program: main's `vanilla_1brc.vs` (`git show origin/main:vs/bench/1brc/vanilla_1brc.vs`, not the branch's hand
transplant). Pair: c0ed2a399106 (entry 30). Data generated here (`generate.js`, unseeded): v500k.txt sha256
43880dd0256c5ed5, m5.txt c89492c3483698ac. cfast: `cc -O3 -march=native -pthread`.

| row                          | wall    | ns/row | hash                     | MAIN phases (ms)                               | note                             |
| ---------------------------- | ------- | ------ | ------------------------ | ---------------------------------------------- | -------------------------------- |
| cfast 500k 1w                | 0.018 s | 36     | b8bc86228a959bc4         | —                                              |                                  |
| cfast 5M 1w                  | 0.110 s | 22     | e1037b4a65aad44a         | —                                              |                                  |
| cfast 5M 4w                  | 0.061 s | 12     | e1037b4a65aad44a         | —                                              |                                  |
| vanilla, stock pair, 500k 1w | 7.891 s | 15,782 | b8bc86228a959bc4 = cfast | slurp 100 · split 1464 · fold 5107 · format 63 | the mint was running (load1 1.4) |
| vanilla, stock pair, 500k 4w | 5.303 s | 10,606 | b8bc86228a959bc4 = cfast | slurp 59 · split 1600 · fold 3379 · format 78  | same                             |

These are loaded-box rows (the pair's mint held one core); the ladder is re-run alternating old/new on the quiet box
after the land. `probes/edge_probe.vs` (64 sites: eight file shapes × four chunk sizes × two chunk fns, each compared
with split-lines' own lines and partition-all's own sizes) answers 64 of 64 on the stock pair at 1 and 4 workers, so
its expectations are the written forms' own.

## 2026-11-14 06:13 AM ET — the mint: six files, 949 s, `stale 0 · doubled 0`

`scripts/pair-build.sh mint` over the frozen tree (builder c0ed2a399106, serial):

| file            | wall    | E rows | records changed |
| --------------- | ------- | ------ | --------------- |
| macros.vs       | 243.6 s | 0      | 59 of 559       |
| analyzer.vs     | (log)   | 0      | 98 of 958       |
| core.vs         | (log)   | 0      | 81 of 2632      |
| jit_wasm.vs     | (log)   | 0      | 62 of 1156      |
| wasm/backend.vs | 63.2 s  | 0      | 6 of 249        |
| wasm/encode.vs  | 34.2 s  | 0      | 53 of 163       |

`RECORDS-CHECK: definitions 9982 · stale 0 · doubled 0 · untagged 0 · unpriced 0`. The handoff's "stale 27" is gone:
its classes were the three files the composition changed and nobody minted (jit_wasm, backend, encode) and the three
kernel ports whose records the tree no longer matched (program_runtime, boot, vars — re-encoded at 05:38).
Link started 06:13:20 AM ET (kernel 2a4912a5e198658c, runtime 7173432cf1c34fae, KERNEL_KEYSTREAM=1).

## 2026-11-14 06:29 AM ET — PAIR 1 LANDED: builder 23818e8019b509d9 · core e4f1ef80bb76bc43 · kernel 2a4912a5e198658c

`pair-build.sh commit link land`: linkstream 4 s · byform-link rc 0, 561 s, `byform VALID: 16208059 B sha
23818e8019b509d9` · byform-land rc 0, 369 s, nine files, both sidecars `SYMTAB-VERIFY … -> OK`, and the land's own gate:

    SPEED-GATE: new 23818e8019b509d9 8.44 s · previous c0ed2a399106c023 8.62 s · ratio 0.98 (tolerance 1.034) -> PASS

The link named one unresolved callee: `UNRESOLVED wasi/fd-filestat x2: vs.core/file-stamp-of-fd`.

### What pair 1 shows (each row measured on it; provenance: tree wt-collate @ 98000097, wasmtime 45.0.1, fresh files)

**A. Landing E's kernel row is missing from the composed tree.** `specs/collate/E-pr-delta.diff` (the 20-line
`prog:wasi/fd-filestat/1` row of program_runtime.vs) is in neither `specs/impl-tests/src/vs/kernel/wasm/program_runtime.vs`
(a5ab1186ec8e2e26) nor the composed tree (`grep -c wasi/fd-filestat` = 0), so `slurp` of a regular file reaches an
unresolved callee through `deferred-text-of → file-range-of → file-stamp-of-fd`. The patch applies clean (offset 1216
lines) to 7a6d04ebdfb59572. Until it rides a pair the true vanilla cannot run on one; the rows below read the text with
`(wasi/path-read file)` (`probes/vanilla_diag.vs`: that one line differs from main's).

**B. The rewrite is right and it is SLOWER than the form as written.** 500k rows, `250000 phases`, answers all equal
to cfast's (b8bc86228a959bc4):

| variant                   | workers | wall    | fold-ms | split-ms |
| ------------------------- | ------- | ------- | ------- | -------- |
| fold walk on              | 1       | 11.66 s | 9467    | 1112     |
| fold walk on              | 4       | 8.82 s  | 7278    | 1240     |
| fold walk off (`VS_F6=0`) | 1       | 8.78 s  | 6486    | 1267     |
| fold walk off             | 4       | 6.83 s  | 5369    | 1139     |

My estimate of the line arm (3–4.5 µs/row) was wrong, and wrong in the hopeful direction: I priced a kernel row called
from an unboxed-less frame at tens of nanoseconds. Measured here (`probes/fold_cost.vs`, one thread, 250,000 lines):

| piece                                                                    | ms   | per line |
| ------------------------------------------------------------------------ | ---- | -------- |
| `prog-h-fold-line-chunks` over 500,000 lines (one `line-range-eol` each) | 1849 | 3.7 µs   |
| `line-range-eol` × 250,000                                               | 1448 | 5.8 µs   |
| `line-range-eol` + `line-range-line` × 250,000                           | 2026 | 8.1 µs   |
| `fold-chunk` over a LineRange chunk (the line arm)                       | 8468 | 33.9 µs  |
| `fold-chunk` over the vector's partition (the window arm)                | 3806 | 15.2 µs  |
| `parse-line` × 250,000                                                   | 2021 | 8.1 µs   |
| `split-lines` of the whole text (500,000 lines)                          | 1976 | 3.95 µs  |

and by hand on the same pair (`probes/proto/proto1.vs`): 500,000 lines skipped by a byte loop in a plain defn — 22 ms;
the line scan alone — 21 ms; that scan with a `bw-view` line, `parse-line` and the helper — 7772 ms. So line discovery
costs nothing once it is a byte loop, and the row's ~15 µs is the strings it makes and frees.

**C. Tests.** `edge_probe` (text by `wasi/path-read`): 64 of 64 at 1 and 4 workers. `fold_site_test`: 28 of 30; the two
reds expect `with-redefs` to reach a defn compiled before the redef form, which this runtime does not do with any
rewrite on or off (`bench/wr/wr_probe.vs`: "through an earlier defn: 1" on the stock pair and on this one; with
`VS_F6=0` the same file has three such reds) — the rows are the test's error and are being rewritten.
`fold_par_test`: 61 of 67, and the SAME six reds with `VS_F6=0` (five `with-redefs` rows of that kind; `(pos? 0)`, the
S2 hinted reduce spawning nothing) — they are the composed pair's, not the direct walk's.

**D. Two more defects of the composed tree, found here, not fixed here.** (i) `VS_F5=0 vs compile` of vanilla answers
rc 75 (`X 2 0 1505 quot`) on this pair with the fold walk on or off, rc 0 on the stock pair: the aggregation-off
route (F1's line fold with site inlining) does not compile vanilla. (ii) The 5M diagnostic row traps on main
(`unreachable`, rc 134) with the text read eagerly — the 5M split; unverified whether the written form does the same.

## 2026-11-14 06:46 AM ET — the row by hand on pair 1, and the second build's change list (frozen)

`probes/proto/proto{1..5}.vs`, each over the whole 500,000-row text on one thread, each answer compared with the
compiler's own (`equal true` on every row); pair 23818e80, quiet box:

| shape                                                                                          | ms        | µs/row |
| ---------------------------------------------------------------------------------------------- | --------- | ------ |
| REF — the compiler's line arm as built in pair 1                                               | 8130–8630 | 16.6   |
| P2 — the scan as an inline byte loop, the line a `bw-view` string, `parse-line`, the helper    | 7772      | 15.5   |
| P3 — P2 with the stage chain written into the loop (`parse-line` → `parse-tenths`), string key | 5746      | 11.5   |
| P4 — the row read from bytes, the key a window (`add-row-w!`), no string made                  | 3218      | 6.4    |
| P5 — P4 with the table hit inline (`probe`, `ld64`, `st64!`)                                   | 1390      | 2.8    |
| P6 — P5 with the hit's fields read by `mmap/i64` in lets                                       | 2186      | 4.4    |
| P7 — the byte row with no table                                                                | 588       | 1.2    |
| P2b — the line scan alone                                                                      | 21        | 0.04   |
| P1 — 500,000 lines skipped by a byte loop (the chunk cutter's job)                             | 22        | 0.04   |

Read: line discovery is free once it is a byte loop; a kernel row called per row costs 0.3–6 µs from this kind of
frame (`add-row-w!` with its eleven operands ≈ 5 µs; `probe` + four `ld64` + four `st64!` ≈ 1.6 µs); P6 and P7 are
slower than their shapes should be because I bound bare memory reads in lets — the demotion the campaign's notes
already name — so they are NOT the floor. The floor on record is the hand bench's 56.7 ns/row (Unit 1, 11-06).

**Build 2 carries (sources frozen at these hashes before its mint):**

| file                           | sha256 (12)  | change                                                                                 |
| ------------------------------ | ------------ | -------------------------------------------------------------------------------------- |
| kernel/wasm/program_runtime.vs | 7a6d04ebdfb5 | Landing E's `prog:wasi/fd-filestat/1` row (`collate/E-pr-delta.diff`) — port re-encode |
| core.vs                        | cd0307fbfa47 | `prog-h-line-skip` (the byte loop); `prog-h-line-chunks` cuts with it                  |
| macros.vs                      | 9ad6760f4fe0 | `-agg-line-arm` emits P2's shape (inline scan, `bw-view` line)                         |
| analyzer.vs                    | 743b828685e5 | the site hands rf and chunk-fn over as the values it wrote (no wrapper fn)             |

and `fold_site_test.vs`'s redefinition rows now compare the site with the form as written (`no-fuse` twins). A rebuild
for the line arm's cost was foreseeable had I measured a kernel row's price before designing on it; charged: one
build, ~35 minutes of this box.

## 2026-11-14 06:56 AM ET — two more hand rows on pair 1 (the census of build 2 was running: REF read 10,607 ms here)

`probes/proto/proto6.vs`, same text, same thread; scale by REF (10,607 here against 8,130–8,630 quiet):

| shape                                                                                                        | ms (loaded) | note                                   |
| ------------------------------------------------------------------------------------------------------------ | ----------- | -------------------------------------- |
| P8 — key a window, table hit inline, value by the program's own `parse-tenths` over the value field's string | 4,688       | 2.2× the compiler's loop; `equal true` |
| P8b — one `bw-view` string a row, counted and dropped, nothing else                                          | 1,600       | one short string ≈ 2.5–3 µs            |
| P8c — `parse-tenths` of a constant string × 500,000                                                          | 2,102       | ≈ 3.3–4 µs a call                      |

The session check of build 2's emitters (dev image 9fe98806, `impl/sxfix-10.log`, no error row): the lowered
`fold-chunk` carries `(clojure.core/long (clojure.core/+ (vs.core/rt-addr lf__agg1) 24))`, the inline scan
`(loop (lq__agg1 lpos__agg1) (if (< lq lhi) (if (= (mmap/u8 (+ lbase lq)) 10) lq (recur (inc lq))) lhi))` and
`x__agg1 (vs.core/bw-view lf__agg1 lpos__agg1 lce__agg1)`; the site reads
`(vs.core/prog-h-fold-site merge-stats fold-chunk cs__f6 {} (fn [] …))`.

## 2026-11-14 07:05 AM ET — build 2 running; 5M rows: the written form on the stock pair and on pair 1

Build 2: port re-encode done 07:03:10 AM ET — `KERNEL-CENSUS … defns 2985 · written 2985 · refused 0 · failed 0`
(759 s), `KERNEL-ENCODE-PARITY: 2985/2985 equal · 0 refused · 0 differ`. Mint of the three changed files started
07:03:33 AM ET over pair 1's records (`scripts/pair-build2.sh`, `MINT_SEED`: the lineage builder's rule, mint only
what changed), then commit, link, land.

While it minted (so these walls are loaded-box walls; the answers are not affected):

| row                                                                                 | wall                   | rc  | answer                   | MAIN                                                |
| ----------------------------------------------------------------------------------- | ---------------------- | --- | ------------------------ | --------------------------------------------------- |
| main's vanilla, STOCK pair c0ed2a39, 5M rows, 1 worker                              | 75.4 s (15,075 ns/row) | 0   | e1037b4a65aad44a = cfast | slurp 1005 · split 16,733 · fold 57,260 · format 60 |
| `vanilla_diag` (text by `wasi/path-read`), pair 1, fold walk OFF, 5M rows, 1 worker | 23.2 s                 | 134 | none                     | trap                                                |

The second row's trap is `unreachable` on main inside `prog:vs.core/rt-cs-split`, called by
`vs.core/prog--clojure-string--split-lines` from the program's `(def lines (str/split-lines text))` (frames mapped
through `bin/van-diag-f6off.names`): on the composed kernel the split of a 5,000,000-line leaf traps, where the stock
kernel splits it in 16.7 s. Not the fold walk's (it is off in that row) and not fixed here; the fold-walk-on path never
calls the split.

## 2026-11-14 07:28 AM ET — PAIR 2 LANDED: builder 07fa0eee01234b16 · core 36d0583ecdeae333 · kernel 2a4912a5e198658c

Mint (three files over pair 1's records) rc 0, 791 s, `RECORDS-CHECK: definitions 9985 · stale 0 · doubled 0`;
byform-link rc 0, 372 s, `byform VALID: 16223581 B sha 07fa0eee01234b16`, `UNRESOLVED-CALLEES … -> CLEAN` (Landing E's
row resolves); byform-land rc 0, 245 s:

    SPEED-GATE: new 07fa0eee01234b16 8.12 s · previous c0ed2a399106c023 8.77 s · ratio 0.93 (tolerance 1.034) -> PASS

(The session then stopped — the account's usage limit — and resumed at 09:41 AM ET; the rows below are from then, on a
quiet box, load1 0.00 before them.)

## 2026-11-14 09:45 AM ET — pair 2: every answer right, the fold-on path still slower, and why

main's `vanilla_1brc.vs` unchanged (true `slurp`), 500,000 rows, every answer b8bc86228a959bc4 = cfast:

| variant                   | chunk   | workers | wall    | slurp | split | fold   | format |
| ------------------------- | ------- | ------- | ------- | ----- | ----- | ------ | ------ |
| fold walk on              | 250,000 | 1       | 19.83 s | 569   | 1190  | 17,124 | 59     |
| fold walk on              | 250,000 | 4       | 17.30 s | 64    | 1149  | 15,856 | 66     |
| fold walk on              | 20,000  | 1       | 20.66 s | 67    | 1106  | 19,173 | 116    |
| fold walk on              | 20,000  | 4       | 16.49 s | 58    | 1088  | 15,079 | 73     |
| fold walk off (`VS_F6=0`) | 250,000 | 1       | 7.98 s  | 61    | 1109  | 5,764  | 59     |
| fold walk off             | 250,000 | 4       | 5.23 s  | 58    | 1178  | 3,757  | 70     |
| fold walk off             | 20,000  | 4       | 4.24 s  | 61    | 1104  | 2,852  | 58     |
| cfast                     | —       | 1       | 0.016 s |       |       |        |        |

`edge_probe` (true `slurp`): 64 of 64 at 1 and 4 workers. `fold_site_test`: 30 passed, 0 failed.

The pieces (`probes/fold_cost.vs` on pair 2, one thread):

| piece                                                                            | ms         |
| -------------------------------------------------------------------------------- | ---------- |
| `prog-h-fold-line-chunks` over 500,000 lines                                     | **10,509** |
| `fold-chunk` over a LineRange chunk of 250,000 lines (the line arm as rebuilt)   | 3,481      |
| `fold-chunk` over the vector's first partition of 250,000 lines (the window arm) | 2,920      |
| `split-lines` of the whole text                                                  | 1,122      |
| `parse-line` × 250,000                                                           | 1,984      |

So the line arm is where it should be (per row it equals the window arm plus the split it replaces: 13.9 µs against
11.7 + 2.2), and the whole loss is the chunk cutter: the byte loop I wrote in core.vs runs at 1.5 µs a BYTE there. The
same loop in a user defn with its operands cast to long ran the 500,000 lines in 22 ms (proto1.vs P1); I moved it into
core.vs without the casts and without a measurement of a core loop — a second rebuild I caused; charged: one build.
Also measured here: `split-ms` is ~1,100 in every row, fold walk on or off — `slurp` is not answering a deferred text
under vs-mesh on this pair, so `(def lines …)` still splits on the caller.

## 2026-11-14 10:12 AM ET — what pair 2's loss is made of, the hinted reduce's root cause, and build 3 (frozen)

All on pair 07fa0eee, quiet box unless a row says otherwise.

**The chunk cutter.** `probes/proto/proto7.vs`, `proto8.vs`, `proto9.vs` (500,000 lines, 6.85 MB):

| shape                                                                        | ms                         |
| ---------------------------------------------------------------------------- | -------------------------- |
| the byte loop in a user defn, operands cast to long (S-A; three params, S-E) | 21 · 32                    |
| the same loop through `apply` — its own frame, boxed operands (S-I)          | 25                         |
| the same loop with no casts, 20,000 lines only (S-B)                         | 103 (≈ 2.6 s for the file) |
| `vs.core/prog-h-fold-line-chunks` as built into pair 2 (S-D)                 | 13,485                     |

**The chunk object.** `probes/proto/proto10.vs`: five `line-range` structs over the text 207 ms (41 ms each); after
`(hash text)` (120 ms) five more 210 ms; 25 vectors holding the text itself 1,061 ms; 25 vectors holding ONE LineRange
of it 0.7 ms; 25 number pairs through pmap 1.4 ms. A container that holds the text directly pays a hash of the whole
text when it is built, every time; nothing caches it. So a LineRange a chunk is 41 ms a chunk at 6.85 MB (S-F / S-H:
25 chunks 1,127–1,613 ms) and ten times that at 5M rows. The arm's next form is therefore: the chunks as number
triples, the chunk fn's loop as a twin that takes the leaf as an operand, the cutter a helper in the user's unit.
It is not built here: by the pieces above it buys parity on one worker and about 1.3× on four while the row costs
what it costs, and it belongs with the row work.

**Arm A** (the written partitions as the engine's units; `probes/vanilla_armA.vs`, 500,000 rows; the box was loaded
by compiles, load1 2.1–2.5, so read the pairs, not the absolutes):

| chunk   | workers | arm A wall · fold | as written wall · fold |
| ------- | ------- | ----------------- | ---------------------- |
| 250,000 | 1       | 9.66 s · 6,801    | 9.07 s · 6,588         |
| 250,000 | 4       | 5.67 s · 3,891    | 6.20 s · 4,388         |
| 20,000  | 1       | 10.30 s · 8,710   | 9.30 s · 7,973         |
| 20,000  | 4       | 5.28 s · 3,555    | 4.95 s · 3,311         |

**`slurp` answers no deferred text to a program** (`bench/dt/dt_probe.vs` under vs-mesh): `wasi/open` 4, filetype 4,
`wasi/fd-filestat` non-nil, `file-stamp-of-fd` `[1 1873726966 6854121 1593835349]`, `file-range-of` non-nil — and
`(slurp file)`: `deferred? false string? true`; `split-lines` of it a vector. W7's rows work; the program's `slurp`
does not reach `prog--slurp--1`'s deferred arm. Not fixed here. It is why split-ms reads ~1,100 in every row.

**The hinted reduce never fired, and why.** `bench/hint/hint_probe.vs`, pair 1 under vs-mesh, 4 workers:
`(fold + (vec (range 100000)))` spawned 4; `(reduce ^{:combiner +} + 0 (range 100000))`, the threaded spelling and the
hinted reduce over `(map inc v)` bump neither dispatch counter. In the walk (dev image 9fe98806, the walk's own form):
`(vs.macros/f6-hint rf)` nil, `(reader-symbol-meta-form rf)` the map `{:combiner +}` — `f6-hint` reads a `_meta`
property, and a symbol's reader metadata lives in the reader's side table. The form the classifier is to emit runs:
`(+ 0 (fold + + (range 100000)))` on pair 2 — 1 worker `serial 1`, 4 workers `spawned 4`, 4999950000
(`bench/hint/fused_probe.vs`). The dev image cannot judge the rest of that path (it is a link where `string?` does not
resolve: `E string?` from `f6-src-inline?`; and a session-compiled `.-name` answers `E name`), so the pair is the test.

**Compile-time findings, not fixed here.** A hand-written twin of the lowered loop (`probes/hand_vanilla3.vs`) did
not finish compiling in 60–240 s on pairs 1 and 2 with every rewrite on or off; a program that names `ex-info` links
the regex module and compiles 425 windows (`hv_v3`: > 120 s where `hb1`, the same file without that defn, takes 7 s).

**Build 3 carries:**

| file                | sha256 (12)  | change                                                                                 |
| ------------------- | ------------ | -------------------------------------------------------------------------------------- |
| analyzer.vs         | 9b68e6ff53f3 | arm A' taken only with `VS_F6_LINES=1`; every site otherwise arm A                     |
| macros.vs           | 01381092f951 | `f6-hint` reads a symbol's reader meta form; the canonical list falls back to its rf's |
| scripts/vs-wasm-leg | c04105272ddd | forwards `VS_F6_LINES`                                                                 |

Mint of the two files over pair 2's records started 10:12:49 AM ET. Consumers: main's vanilla at parity with the form
as written; `fold_site_test`; `fold_par_test`'s S2/S3 rows and `hint_probe` under vs-mesh for the hinted reduce.

## 2026-11-14 10:16 AM ET — the 5M "trap" is an out-of-memory in the split, and why the program's `slurp` is eager

The 5M rows of 07:05 AM read their own stderr wrong: the run prints, before the trap,

    out of memory: no memory left in the slab, building a string. A compiled program frees only what an atom's write
    replaces (vs/docs/architecture.md, Memory).

from the frame two under `cs_split_leaf` (the composed kernel's A-FIX split: 8,192-part staging chunks joined by
`vec_concat`). So on the composed pairs the eager split of 5,000,000 lines does not fit the slab under vs-mesh, where
the stock pair's split fits (75.4 s, answer equal to cfast). CORRECTION to the 07:05 entry: "the split row traps" →
"the split runs out of memory".

The program's `(slurp file)` never reaches `core.vs prog--slurp--1` (where Landing E put the deferred text): the
analyzer lowers a non-literal source to `(let [java-io-f__ f] (if (string? java-io-f__) (slurp java-io-f__)
(vs.interop/-slurp java-io-f__)))` (analyzer.vs `java-io-form`) and that inner `slurp` is the WASI arm, which answers
the whole text. So W7's deferred text, `split-lines`' lazy FileRange and the fold-forward chain behind them are
unreachable from a program on this tree, and vanilla at 5M rows needs them (or the split's memory) to run at all.
Neither is fixed here.

## 2026-11-14 10:46 AM ET — PAIR 3 LANDED (f6f77930af7962a7 · core 401ff7f0fba7c8fb) and the closing ladder

Mint of two files rc 0, 424 s, `stale 0 · doubled 0`; byform-link rc 0, 681 s, `byform VALID: 16227302 B sha
f6f77930af7962a7`, callees CLEAN; byform-land rc 0, 350 s, `SPEED-GATE: new f6f77930 7.98 s · previous c0ed 8.69 s ·
ratio 0.92 (tolerance 1.034) -> PASS`.

`edge_probe` 64 of 64 at 1 and 4 workers; `fold_site_test` 30 passed, 0 failed.

**The closing ladder** (`scripts/after-land.sh ladder2`, two alternating rounds, box quiet — load1 0.63 at the start;
main's `vanilla_1brc.vs`, 500,000 rows; every answer b8bc86228a959bc4 = cfast; best of the two rounds, the other in
brackets):

| chunk   | workers | STOCK pair c0ed wall · fold | pair 3, walk off wall · fold | pair 3, walk on (arm A) wall · fold |
| ------- | ------- | --------------------------- | ---------------------------- | ----------------------------------- |
| 250,000 | 1       | 5.36 s (5.41) · 3,921       | 7.87 s (8.16) · 6,425        | 7.39 s (8.82) · 6,054               |
| 250,000 | 4       | 3.95 s (4.72) · 2,506       | 6.23 s (6.96) · 4,686        | 5.56 s (6.66) · 4,047               |
| 20,000  | 1       | 5.45 s (5.47) · 3,973       | 8.00 s (8.03) · 6,510        | 8.30 s (8.79) · 6,870               |
| 20,000  | 4       | 3.58 s (3.66) · 2,096       | 4.24 s (4.60) · 2,854        | 4.88 s (5.02) · 3,302               |

cfast: 0.016 s at 1 worker, 0.014 s at 4. 5,000,000 rows, chunk 250,000: stock pair 50.05 s at 1 worker (split
11,218 · fold 37,914) and 28.41 s at 4 (split 10,743 · fold 16,803), answers e1037b4a65aad44a = cfast; pair 3 rc 134
(the split's out-of-memory); cfast 0.050 s at 4 workers.

Read: (1) the rewrite (arm A) is at parity with the form as written — inside the round-to-round spread at two chunks,
5–15 % behind at 25 chunks, where pmap batches the chunks and the engine spawns one future each. (2) THE COMPOSED PAIR
IS ABOUT 1.6× SLOWER THAN THE STOCK PAIR ON THIS PROGRAM WITH EVERY REWRITE OF THIS LANE OFF (fold 6,425 against 3,921
ms on one worker). That is the collated landings', not the fold walk's.

**Where the 1.6× is** (`probes/cost_min.vs`, one thread, both pairs back to back):

| piece                                                                    | stock     | pair 3    |
| ------------------------------------------------------------------------ | --------- | --------- |
| `split-lines`, 500,000 lines                                             | 1,004     | 1,072     |
| `fold-chunk` over a vector partition of 250,000 lines (the lowered loop) | **1,894** | **2,792** |
| `parse-line` × 250,000                                                   | 2,034     | 1,782     |
| `subs` × 250,000                                                         | 657       | 543       |
| a 2-vector × 250,000                                                     | 947       | 899       |
| `parse-long` × 250,000                                                   | 371       | 350       |
| `index-of` × 250,000                                                     | 726       | 673       |

Every primitive is as fast or faster on the composed pair; the lowered aggregation loop is 47 % slower. Switches on
pair 3 (one worker, fold-ms): walk off 6,154 · and `VS_F5_SPLICE=0` 5,876 · and `VS_F1=0` 26,049.

**Pair 3 regression, mine:** with the hint readable, a program holding a hinted reduce no longer compiles —
`hint_probe.vs`: rc 75, `X 2 0 1473 string?`; `fold_par_test` gives no summary. `f6-src-inline?` calls `string?`,
which compiler-band code cannot call; the region also calls `identical?` (macros.vs's own header: not available to
this namespace) and compares keywords with `=`. The classifier behind the hint had never run on any pair.

## 2026-11-14 10:52 AM ET — the composed tree's 1.6× found: the fused nine-operand table row; build 4 (frozen)

`probes/pscr_cost.vs`, pair f6f77930, one thread, 250,000 rows over 407 stations, both ways into the same kind of table
and the two tables equal:

| row                                                                                                              | ms    | net of the loop | per row |
| ---------------------------------------------------------------------------------------------------------------- | ----- | --------------- | ------- |
| `(add-row! tab name t t t 1 0 0 0)` — SPEED-UNIT-2 item E, what the generated helper calls                       | 1,833 | 1,239           | 4.96 µs |
| `(stage! tab 0 t) (stage! tab 1 t) (stage! tab 2 t) (stage! tab 3 1) (add! tab name)` — the helper before item E | 837   | 243             | 0.97 µs |
| the loop alone                                                                                                   | 594   |                 |         |

Item E's change list carried an estimate of −0.5 … −0.7 µs a row and no pair measurement. A call of nine operands is
past the fixed-operand limit (the same limit as the walk's nine-parameter defn of the 05:27 entry) and pays the
many-operand path on every row. +4 µs a row is the lowered loop's whole loss against the stock pair (11.2 against
7.6 µs a row).

**Build 4 carries** (macros.vs a04c5119c962, the only file minted):

- `-agg-helper-defn`'s row is nf `stage!` calls then `add!` again (`-agg-helper-row`; the body pair c0ed was built
  with, `git show ac297888fe^:vs/src/vs/macros.vs`).
- `f6-hint` is the tree's original again: the hint stays unread until the classifier behind it is ported to this
  namespace's own idioms (`string?`, `identical?`, keyword `=`), which is its own unit with its own vehicle.

Consumers: the ladder against the stock pair; `fold_site_test`, `fold_par_test`, `pscr_agg_test`, the splice tests.

## 2026-11-14 11:35 AM ET — PAIR 4 LANDED (1f029f7843178952 · core 63efe00dfa36ad09): the 1.6× is gone; three findings; build 5 (frozen)

Build 4 (macros.vs a04c5119c962 only): mint 250 s, `stale 0 · doubled 0`; byform-link 374 s, `byform VALID: 16226945 B
sha 1f029f7843178952`, callees CLEAN; byform-land 258 s, `SPEED-GATE: new 1f029f78 8.05 s · previous c0ed 8.83 s ·
ratio 0.91 (tolerance 1.034) -> PASS`. `edge_probe` 64 of 64 at 1 and 4 workers; `fold_site_test` 30 passed, 0 failed;
`fold_par_test` compiles again: 61 passed, 6 failed (the five with-redefs rows and the hinted-dispatch row, as on pair
2); `hint_probe` compiles again, every hinted reduce serial.

**The ladder** (`scripts/after-land.sh ladder2`, two alternating rounds, load1 1.2–1.5; main's `vanilla_1brc.vs`,
500,000 rows; every answer b8bc86228a959bc4 = cfast; fold-ms, best of the two rounds, the other in brackets):

| chunk   | workers | STOCK pair c0ed | pair 4, walk off | pair 4, walk on (arm A) |
| ------- | ------- | --------------- | ---------------- | ----------------------- |
| 250,000 | 1       | 3,818 (3,949)   | 4,019 (4,159)    | 3,924 (3,984)           |
| 250,000 | 4       | 2,771 (2,782)   | 2,502 (3,585)    | 2,617 (2,813)           |
| 20,000  | 1       | 3,850 (3,870)   | 4,331 (4,390)    | 4,390 (4,748)           |
| 20,000  | 4       | 2,005 (2,088)   | 1,762 (1,865)    | **2,538 (2,587)**       |

Walls: stock 5.17–5.39 s at 1 worker, 3.30–4.29 s at 4; pair 4 5.35–6.16 s and 3.25–5.04 s. split-ms 1,000–1,300 in
every row. cfast 0.015–0.017 s at 1 worker, 0.014 s at 4. 5,000,000 rows: stock pair 49.8 s at 1 worker (split 10,222 ·
fold 38,780), 30.6 s at 4 (split 11,334 · fold 18,373), answers e1037b4a65aad44a = cfast; pair 4 rc 134 (the split's
out-of-memory, as pairs 1–3); cfast 0.165 s at 1 worker, 0.049 s at 4 (the box scales C 3.6× on its 4 cores:
`lscpu` 4 cores, 1 thread a core).

Read: the composed pair with this lane's rewrites off is back within a few percent of the stock pair (pair 3: 6,425
at 250,000 / 1 worker). The rewrite itself is at parity at two chunks and **40 % behind the written form at 25 chunks
on 4 workers**.

**Finding 1 — the engine ran the merges after every join.** `probes/sched_probe.vs`, pair 4, 25 chunks, 4 workers,
one process: the units alone through pmap 2,002 ms (the first parallel phase of the process) · the 25 merges alone
652 ms (26 ms a merge of 407 stations) · the written schedule (lazy pmap under reduce) 2,134 · the engine 2,256 · the
engine's units alone 1,589. So the engine's 2,256 is its units and then its merges; the written form's merges run on
the caller while the workers fold. `probes/sched2_probe.vs` (a user-level mirror: one future a slice, the partial
merged as its unit joins): 1,830–2,118 ms at windows 6, 8 and 32 against 1,937–2,275 for the written form and 2,273
for the engine as landed; one worker 3,866–4,327 against 4,148–4,382 and 4,678.

**Finding 2 — the 5M out-of-memory is A-FIX's per-chunk `vec_concat`.** `cs_split_leaf` (program_runtime.vs) folds
each 8,192-part staging chunk into the result with `kernel/vec_concat`, which re-packs the whole left vector's
interior (vec.vs `vec_pack`): 5,000,000 lines are 610 concats over a growing vector nothing frees inside the call.
Backtrace of the pair-4 run: `_start` → form15 (`(def lines (str/split-lines text))`) →
`prog--clojure-string--split-lines` → `prog:vs.core/rt-cs-split` → two kernel frames, `unreachable`, after 15.9 s.
The stock pair's one staging block (320 MB for 5M parts) fits its 2 GiB.

**Finding 3 — a `quot` call compiled into vs.macros is not served.** `VS_F5=0 vs compile` of main's vanilla on pair 4:
rc 75, `X 2 0 1505 quot` — `-f1-let-covered?`'s evenness test, the one quot in executed macros code. The F6
classifier's lattice proofs call `quot` four times and `max` twice, `string?` once and `identical?` twice; none of
that region had run before build 3 read the hint. (The dev session is no witness for this namespace's vocabulary: a
session-compiled `(quot 7 2)`, `(string? "a")` and `(identical? 1 1)` in vs.macros all answer.)

**Measured and not acted on here:** hand prototype P3 (the row's chain written into a `bw-view` line loop,
`probes/proto/proto2.vs`) with the byte-window switch on and off, pair 4, one thread, the box loaded by the port
re-encode: `VS_F4` unset 6,320 and 6,161 ms, `VS_F4=0` 4,982 and 6,103 — no gain from the pass on the shape it was
written for. The F5 line arm spelled its base, scan and `\r` test with `clojure.core/` names; the kernel pass reads
those callees by the bare and `vs.core/` spellings only (program_runtime.vs `bw_intro`), as `-f1-helper` writes them.

**Build 5 carries** (frozen 11:35 AM ET):

| file                           | sha256 (12)  | change                                                                                                                                                                                                                                                                                                                                                                     |
| ------------------------------ | ------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| core.vs                        | c4d01aa73de7 | `prog-h-fold-site` walks pmap's own lazy window (`prog--thread-pmap--2` over the unit runner) and hands each partial to rf as its unit joins                                                                                                                                                                                                                               |
| kernel/wasm/program_runtime.vs | c2e8558a0140 | `cs_split_leaf` appends each part by `vjl` (the generic arm's linear conj): no staging block, no count pass, no `vec_concat`                                                                                                                                                                                                                                               |
| macros.vs                      | d4ef183743c6 | the F6 classifier region in this namespace's vocabulary (`f6-hint` reads the reader's meta form; `-f6-quot`, `-f6-max`; `analyzer-string?`; `-strict-eq`; recipes and spell markers as strings by `-val-eq`); `-f1-let-covered?` without `quot`; the line arm's base / scan / `\r` test in `-f1-helper`'s spelling, `long` `<` `=` added to `-agg-core-shadowed?`'s roster |

Consumers: the ladder at 2 and 25 chunks against the stock pair; 5M rows at 1 and 4 workers (the answer cfast's);
`fold_site_test`, `fold_par_test` (its hinted-dispatch row), `hint_probe` under vs-mesh, `split_lines_contract_test`,
`pscr_agg_test` and the two splice tests, `edge_probe`; `VS_F5=0 vs compile` of main's vanilla; and, as measurement
only, `VS_F6_LINES=1` with `VS_F4` unset and `0`.

Left out of this build, by name: a `^{:combiner M}` reduce whose M is a user merge fn (VSv1's
`bench/1brc/idiomatic_1brc_fold.vs` shape) stays serial — the classifier admits `+ * min max conj` only (W8's S2/S4),
and the F1 producer (P-A) refuses every site today: `f6-xf-stage-spell` compares the SPEC's kind names to numbers.

## 2026-11-14 12:10 PM ET — PAIR 5 LANDED (2acb8a66eb728030 · core 0266ff9585b83eab): two fixes hold, the hinted reduce traps the compiler; build 6 (frozen)

Build 5: port re-encode 684 s census + 328 s emit (`KERNEL-ENCODE-PARITY: 2985/2985 equal · 0 refused · 0 differ`); mint
of macros.vs and core.vs 555 s, `stale 0 · doubled 0`; byform-link 362 s, `byform VALID: 16247832 B sha
2acb8a66eb728030`, callees CLEAN; byform-land 268 s, `SPEED-GATE: new 2acb8a66 8.04 s · previous c0ed 8.60 s · ratio
0.93 (tolerance 1.034) -> PASS`.

**Holds on pair 5** (`after-land.sh probe`, load1 0.9–1.7; main's vanilla, 500,000 rows, every answer cfast's):

| row                            | fold-ms |
| ------------------------------ | ------- |
| walk on, 2 chunks, 1 worker    | 3,863   |
| walk on, 2 chunks, 4 workers   | 2,664   |
| walk off, 2 chunks, 1 worker   | 3,871   |
| walk on, 25 chunks, 1 worker   | 4,356   |
| walk on, 25 chunks, 4 workers  | 2,023   |
| walk off, 25 chunks, 4 workers | 2,044   |

The engine's schedule is the written form's now (pair 4: 2,538 / 2,587 against 1,762 / 1,865). `edge_probe` 64 of 64 at
1 and 4 workers; `fold_site_test` 30 passed, 0 failed. **5,000,000 rows run on the composed tree**: 4 workers 28.1 s
(split 9,931 · fold 17,243), answer e1037b4a65aad44a = cfast (the stock pair 30.6 s; pairs 1–4 rc 134).

**REGRESSION ON PAIR 5, MINE: a hinted reduce stops the compile with a trap.** `(def b (reduce ^{:combiner +} + 0
(range 100000)))` by `vs run`: rc 134, `unreachable` under `vs.analyzer/f6-pb-subst` → `vs.macros/f6-source-reduce-fused`
→ `f6-walk-top` → `f6-classify` → `f6-src-inline?` → `inferPurity` → `purity-infer` → `readFusionFlags` → `-obj` →
`leg:host.property-get` → `program/flen`: the purity walk reads `(.-length kvs)` of a rest-arguments object, which this
builder does not serve. So `fold_par_test` and `hint_probe.vs` do not compile on pair 5 (pair 4: they compile, every
hinted reduce serial). Charged: one build (build 6), 15 minutes by build 4's stage walls — the purity call was in the
region build 5 ported and no vehicle of mine had run it.

**The vehicle found with it.** A program run by the landed pair can call the image-compiled classifier
(`vs.macros/f6-…`, the mint's own compile of macros.vs) on forms it builds with `vs.form-runtime/makeList` over
`vs.kernel-collections/reader_accum_push` (`bench/hint/m1.vs`, `m3.vs`, `m4.vs`; quoted data and `read-string`'s are
not reader forms: `isList` false; `makeVector` traps in a program). On pair 5: `f6-range-proof "add"` over
`(range 100000)` true; `f6-lattice` true; `f6-stage-recipe` `(map inc)` stateless, `(take 3)` sequential,
`(comp (map inc) (dedupe))` split-merge; `f6-xf-veto`, `f6-xf-bounds-ok`, `f6-reduced-scan`, `f6-src-decompose`,
`f6-xf-spell`, `f6-combiner-decision` with the hint handed in, `f6-emit` (`(+ 0 (fold + + (range 100000)))`) as
written — and `(f6-seed-form "min")` answers **9223372036854776000**: a Long literal past 2^53 written in macros.vs
arrives rounded, so the min / max seeds were wrong.

**Build 6 carries** (macros.vs abc088559a8e, the only file minted; frozen 12:10 PM ET):

- no `inferPurity` call in the F6 region: a stage or reducer fn is pure when it is a bare or clojure.core symbol of a
  roster (`-f6-pure-fn?`: inc dec + * - min max identity odd? even? pos? neg? zero? conj), and `f6-src-inline?` takes a
  call source only as `(range …)` of one to three Long literals (`-f6-range-lits?`); anything else is refused, the
  site as written;
- `f6-seed-form`'s min / max seeds are forms the program evaluates from `(bit-shift-left 1 62)`;
- `+` and `*` sites need a Long-literal start value (a Double or a var start would be added in another order).

Consumers: `bench/hint/h2.vs` and `h3.vs` by `vs run`, `hint_probe.vs` under vs-mesh, `fold_par_test`; then the whole
ladder once, on that pair.

## 2026-11-14 12:45 PM ET — PAIR 6 LANDED (fff078ba7b1509d4 · core 6f665968a89eb965): the closing rows

Build 6 (macros.vs abc088559a8e only): mint 325 s, link 387 s (`byform VALID`, callees CLEAN), land: `SPEED-GATE: new
fff078ba 8.74 s · previous c0ed 9.30 s · ratio 0.94 -> PASS`.

**The hinted reduce fires.** `hint_probe.vs` compiles; `(reduce ^{:combiner +} + 0 (range 100000))` under vs-mesh:
1 worker `serial 1`, 4 workers `spawned 4`, 4999950000. `bench/hint/h2.vs` by `vs run` (dispatch units): range 1 ·
max over a literal vector 1 · conj 1 · a vector held in a var 0 · a Double start 0 · a user combiner 0 (the last three
refused by rule: the site as written). `VS_F5=0 vs compile` of main's vanilla: rc 0.

`edge_probe` 64 of 64 at 1 and 4 workers; `fold_site_test` 30 passed, 0 failed; `fold_par_test` 61 passed, 6 failed —
the five with-redefs rows (identical with the walk off: VS binds an already-compiled caller directly) and the
dispatch-counter row, which reads `spawned` on one thread where the engine counts a serial unit (4 workers: spawned 4).
On pair 5's copy, same sources but the classifier: `split_lines_contract_test` 92/0, `agg_stage_splice_test` 120/0
(its arm count follows the added line arm), `fold_fusion_test` 163/0, `fold_engine_reduced_test` 6/0,
`clojure_string_test` 441/0; `agg_splice_barrier_test` 26/1 (the `{:tag long}` defn that answers a vector — the same
with `VS_F6=0` and on pair 2); `pscr_agg_test` compiles now and stops at a ClassCastException in one form (not chased).

**Ladder** (`after-land.sh ladder2`, two alternating rounds; main's vanilla, every answer cfast's; fold-ms, both rounds):

| rows · chunks | workers | STOCK c0ed    | pair 6 walk on | pair 6 walk off |
| ------------- | ------- | ------------- | -------------- | --------------- |
| 500k · 2      | 1       | 3,967 · 3,780 | 4,020 · 4,070  | 4,301 · 4,066   |
| 500k · 2      | 4       | 2,151 · 3,377 | 3,443 · 3,109  | 3,379 · 3,021   |
| 500k · 25     | 1       | 4,081 · 4,219 | 4,481 · 4,366  | 4,228 · 4,402   |
| 500k · 25     | 4       | 2,192 · 2,041 | 2,176 · 2,020  | 2,331 · 2,004   |

Walls 5.2–5.7 s at 1 worker and 3.3–4.8 s at 4 on both pairs. 5,000,000 rows: stock 47.5 s (1 worker) and 30.5 s (4);
pair 6 at 4 workers 27.7 s (split 10,596 · fold 16,240), cfast's answer; cfast 0.140 s and 0.048 s.

**The target prototype** (`probes/vanilla_target.vs`, hand-written, NOT a compiler result) and the hand-tuned
`bench_stream.vs`, same pair, same box, two rounds:

|                                                   | 500k 1w          | 500k 4w               | 5M 1w                     | 5M 4w                 |
| ------------------------------------------------- | ---------------- | --------------------- | ------------------------- | --------------------- |
| vanilla, pair 6 (wall)                            | 5.3 s            | 3.3–4.8 s             | (stock 47.5 s)            | 27.7 s                |
| prototype, the user's chunk size (wall · fold-ms) | 0.46 s · 117–126 | 0.41–0.45 s · 116–120 | 2.23–2.30 s · 1,008–1,162 | 1.80–1.84 s · 721     |
| prototype, 4 chunks (wall · fold-ms)              |                  |                       | 1.89–1.91 s · 758–793     | 1.39–1.45 s · 363–379 |
| bench_stream (wall · worker-ms)                   | 0.30 s · 39–43   | 0.24–0.29 s · 23–26   | 0.53–0.55 s · 330         | 0.38–0.42 s · 140–150 |
| cfast (wall)                                      | 0.017 s          | 0.014 s               | 0.140 s                   | 0.048 s               |

The prototype's remaining time at 5M is the read (slurp 550–690 ms), the serial line cut (220–270 ms) and the user's
merge (26 ms a merge of 407 stations). Against stock vanilla on 17 edge inputs × 3 chunk sizes × 2 worker counts it
agrees on 101 of 102 runs; the other (2,600 names, one line a chunk, 4 workers) passed the script's 30 s cap.

**Charged to this lane, in all:** four rebuilds — the line arm's estimate (build 2), the cutter's byte loop put in
core unmeasured (build 3), the classifier ported with no vehicle to run it (build 6), and the engine's
join-then-merge schedule that stood on pairs 1–4 (fixed in build 5).
