# U2.0 item 7: the file-window scratch, skeptic 2 of 2 (thread safety and the mesh)

Written 2026-11-06, about 7:05 PM ET. Reviews brief §2.2 "A file range (U2.4)"
(`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md:338-353`), U2.4 (`:1336-1365`), §2.6 (`:498-531`),
§2.7 (`:533-591`) and §6 A (`:1419-1422`). It reads them against root CLAUDE.md rule 12 (`CLAUDE.md:364-416`,
clauses (a) to (d) at `:409-416`), PLAN.md §2.A (`vs/bench/runs-2026-11-05/cspeed/PLAN.md:85-183`),
memory-model.md §THE TALLY (`vs/docs/memory-model.md:146-`), vs-mesh's header (`vs/term/hosts/wasmtime/vs-mesh:1-30`,
`Inst` at `:118-134`) and transform.py (`vs/wasm-threads/transform.py:13-20`, `:263-293`, `:680-691`).

Provenance tags: [V] means read in this session at the cited line. [M] means measured in this session (one probe,
below). Anything else is marked unknown.

## Verdict: UNSOUND as written. SOUND-WITH-AMENDMENTS once the 7 blocking amendments below are taken.

The core of the design holds:

- a per-thread fd instead of a shared fd;
- a PSCR-backed window;
- copy-out before anything crosses a thread;
- no replay of a file.

Seven points are wrong or unspecified in ways that give wrong answers or break rule 12. Each fix is a design-text or
U2.4 change-list amendment. No kernel source has to change before the freeze.

## The measurement

**What WASI's filestat returns.** Probe: `u2/reviews/filewindow-2-filestat-probe.wat`. It runs `path_open` and then
`fd_filestat_get`, and writes the raw 64-byte struct to stdout. It ran under wasmtime 45.0.1 (CLI, `--dir d::/`) and
under the Python `wasmtime` package 50.0.1 (vs-mesh's embedding). Both gave the same struct [M]:

| case                                                                                      | dev | ino                  | size | mtim            | ctim          |
| ----------------------------------------------------------------------------------------- | --- | -------------------- | ---- | --------------- | ------------- |
| base                                                                                      | 1   | 11908195785918464179 | 12   | …628102186576   | …628097271629 |
| same-size rewrite in place, mtime restored with `touch -d` (host ctime moved to …649.378) | 1   | same                 | 12   | same            | **same**      |
| `chmod 600`                                                                               | 1   | same                 | 12   | same            | same          |
| a new file renamed over it                                                                | 1   | 11570760020717070097 | 12   | same (restored) | changed       |

The host values were `dev=65024 ino=1206562`.

What follows from it:

- WASI's `dev` is a constant 1, so it adds nothing to the stamp.
- `ino` is a 64-bit host-derived hash, the same in both embeddings. That means a stamp taken on main compares equal
  on a vs-mesh worker, and replacing the file is caught.
- WASI's `ctim` is **not** the host ctime: it did not move when the host ctime did. Adding it to the stamp would catch
  nothing more.
- A same-size rewrite with mtime restored is **invisible** to the stamp (dev, inode, size, mtime). So is any rewrite
  inside the filesystem's mtime granularity.

## Items

### B1 (BLOCKING): the FRAME check cannot accept two live frames in one arm

**Line.** PLAN.md:137 ("Every `vs.ThreadUnsafePscr/*` row traps unless the table it is given is the current FRAME")
together with brief:343-344 (the window is "a PSCR frame under the FRAME/LIFO check") and §2.6:502 (the F5 table is
also a PSCR frame).

**The failure.** A fused arm over a file range with F5 inside it has two frames live at once: the window and the
table.

- Whichever opened second is the current FRAME.
- Every row on the other one traps.
- If the window opens second, the per-row table update traps on row 1.
- If the table opens second, the window's next block refill traps.

Growth breaks too. Growth bumps TOP of the current run (PLAN.md:131-135), so the frame underneath cannot grow without
overrunning the one above it.

**Amendment.** One PSCR frame per fused arm, opened once and closed in `finally`.

- The window is a fixed-capacity sub-allocation at the frame's base. The F5 table bump-allocates above it.
- The FRAME check takes that one frame's handle.
- A line longer than the window is a deopt. It is never growth under a live table. The deopt is B4's stamped rerun.

Write this into §2.2 and into U2.4's change list. Add a U2.4 test: F5 over a file range with a line longer than the
window.

### B2 (BLOCKING): a short read is masked in §2.2 and thrown in U2.4

**Line.** Brief:345-346 says a short read leaves stale bytes and the SWAR loads are masked to the valid length. That
reads as "continue with fewer bytes". U2.4 (brief:1352) says a short read answers the stamp's `IOException`.

**What the kernel does.** `wasi/pread!` (`program_runtime.vs:21232-21250` [V]) leaves its loop both on a WASI errno
(`br-if rd (fd_pread …)`) and on 0 bytes. It answers the bytes it got. An I/O error and an end of file therefore look
the same to the caller.

**The failure.** A file is shortened between the stamp and the read. This is the mesh case: worker k opens after
main stamped it.

- Under §2.2's text, worker k masks and goes on.
- Its last line comes out truncated and is indistinguishable from "a final line with no newline".
- The result is wrong and nothing throws.

**Amendment.** The window row compares `got` with `min(block, range_end − off)`. A shortfall before `range_end`
throws the stamp's `IOException`. That holds whether the cause is an error or a truncation. Masking governs only the
final block's tail, where `got` reaches the range end exactly.

U2.4's test must hit the shortfall on a **worker** of a 4-worker vs-mesh run, not only on main.

### B3 (BLOCKING): "no byte past it is read" is false for a masked SWAR load

**Line.** Brief:345-346 against rule 12(c) (`CLAUDE.md:412-413`: "fully overwritten by each use before any read").

**The failure.** An 8-byte SWAR load at `valid − 3` loads 5 bytes the current fill never wrote. Masking discards them
after the read. The load still reads stale scratch, and those bytes can be left over from this thread's previous
frame. The brief's sentence claims compliance that the mechanism does not deliver.

**Amendment.** Each fill writes an 8-byte pad after the valid count, for example a `\n` sentinel followed by
non-matching bytes. Writing it is part of the window's own initialisation, not a zeroing of freed memory. Then every
SWAR load reads bytes this fill wrote. Size the window capacity as block + carry + 8.

Restate the sentence as "every byte a load touches was written by this fill".

### B4 (BLOCKING): a deopt rerun re-reads the file with no stamp check

**Lines.**

- §2.7 (brief:565-570): "Any deopt reruns the **original form as written**."
- §2.2 (brief:353): a file range "is not replayable".
- §2.8 (brief:611-613): the elided `(def text (slurp file))` is materialised in a later world by re-reading.

**The failure.** Under U2.4's elision, the original form's `lines` stands on `text`, so a deopt (an integral Double,
a key past 8,191 B, a cap overflow, or a line longer than the window per B1) materialises `text`.

- If that is a plain `slurp`, it reads whatever the file is now.
- The rerun's answer then belongs to a different file than the `text` the program defined.
- The two texts contradict each other. One says a file range is never rerun; the other says every deopt reruns the
  original form.

**Amendment.** Under elision, materialising `text`, whether for a deopt rerun or a later world, is a stamped read:

1. open the file and compare the stamp;
2. read the whole range, failing on a shortfall (B2);
3. run `fd_filestat_get` on the same fd again after the last byte and compare.

A mismatch at either check throws the §6 A `IOException`, naming the stamp. It is never a silent fresh slurp.

§2.7's deopt bullet gains this sentence. §6 A's report records the blind spot measured above: a same-size rewrite with
mtime restored, or inside mtime granularity, passes. Under the ruling that is the accepted residue. Add a
`file_range_test` case: a deopt (an integral Double in the file) after the file is replaced, which throws.

### B5 (BLOCKING): line-aligned splits are unspecified at the edges

**Lines.**

- §2.7 (brief:537-541): "a file range by byte offsets aligned forward to a line start".
- core.vs:17277-17278 and :17348 [V]: `split-lines` drops the trailing run of empty lines (Java's split), and `""` is
  one empty line.

**The failures:**

1. **Off by one at the boundary.** A line start is offset 0 or the byte after a `\n`. Deciding whether nominal offset
   `o_i` is a start needs byte `o_i − 1`, not byte `o_i`. Getting this wrong drops or duplicates one line whenever
   `o_i` lands exactly on a line start.
2. **A line spanning several nominal offsets** (fewer lines than W, or one long line) makes `s_i > s_{i+1}`.
   Slices must be clamped monotone, and an empty slice must be allowed.
3. **Trailing empty lines.** If each slice drops its own trailing empties, empty lines in the middle of the file are
   lost whenever they fall at a slice end. If no slice drops them, the file's real trailing run is kept. Either way
   W = 4 and W = 1 disagree.
4. **The block boundary inside a slice.** The carry (copy `[lo, valid)` to the window front, then `pread!` after it)
   must use the same rule. It is under B1's capacity bound.

**Amendment.**

- Before splitting, main computes the effective end E once, with a stamped read of the file's tail stepping back over
  `\r?\n` (core.vs:17348's rule).
- Every slice clamps to E. Slice i owns the lines whose start lies in `[o_i, o_{i+1})`. A slice reads past `o_{i+1}`
  only to finish its last line.
- `len = 0` gives one empty line. A file of only newlines gives none.

U2.4's tests gain:

- an offset exactly at a line start;
- an offset on the `\n` of a `\r\n`;
- a line longer than len/W;
- a file of only `\n\n\n`;
- `"a\n\n\n\n"` at W = 2 and W = 4, equal to W = 1.

### B6 (BLOCKING): a window address can leave as a scalar that no backstop sees

**Lines.**

- §2.2 (brief:347-349): no cursor, value word or slot names the window.
- §2.6:524-528: only a boxed-Long handle leaves, and "a Long is a scalar to the tally".
- PLAN.md:149-152: the backstops are `tally_hold` d=0, `tally_permanent` and `eve_region_bind`.

**The failure.** This is the "frame read by another thread through a slice's partial" case.

- The line window `[base lo hi]` is three i64 locals (brief:356), and `base` is a raw address.
- A closure or lazy cell that captures them is a value holding Longs. It passes every backstop: `pm_unit_end_hold` is
  `tally_hold v` then `pm_unit_end` (`program_runtime.vs:27422-27424` [V]), and `tally_hold` sees only value words
  (`tally.vs:1312-1316` [V]).
- One example: `pmap` with a stage returning `(map f chunk)`, a lazy seq over windows, as the partial.
- When main realises that partial, it reads worker k's frame. By then the frame has been closed and possibly refilled
  by k's next slice. The result is a cross-thread read of stale scratch, and nothing traps.
- The same applies to `wasi/pread!` taking any address (`mm_a`, `program_runtime.vs:21435-21436` [V]).

**Amendment.**

- **A compile-time obligation.** In a fused arm, the window locals have no use except the masked loads, the F5 step
  and `bw-view`. Any other use makes the site arm (d): a capture, a store, a call that is not inlined, or a `lazy-seq`
  or `fn*` body. `VS_RUNG=why` names it.
- **A runtime check.** Every window row takes the frame handle and runs the FRAME check. A tier-2 loop hoists the check
  to arm entry. Another thread's FRAME global differs, so a handle that reached another thread traps there.
- U2.4 gains a test: a 4-worker `pmap` returning a lazy seq of lines over a file range. It must equal the serial run
  (via materialisation), not trap and not differ.

### B7 (BLOCKING): the PSCR globals could enter the mesh's adopted globals image

**Line.** `transform.py:263-293` [V] picks the image by set site alone: "mutable i32 globals whose every `global.set`
is inside `_start`". It has no name exclusion. Workers adopt the image on their first task (`transform.py:13-20` [V]).

**The failure.** Tier 2 inlines the step, and with it the bump of `ThreadUnsafe_THW_PSCR_TOP`, into the arm.
Suppose that arm is a top-level form compiled into `_start` and no other function sets the global. Then the global is
an image member, and every worker adopts main's RUN, TOP, END and FRAME. They all bump into main's run, which is
shared scratch and breaks 12(a).

PLAN.md:119 says "per instance, so each mesh worker has its own". That holds for the kernel's row functions, which
are separate functions. It is not proven for the inlined step. Whether top-level forms are emitted inside `_start` or
called from it: **unknown** (not read).

**Amendment.**

- `ThreadUnsafe_THW_PSCR_*` (and every `ThreadUnsafe_` global) is set only inside kernel row functions. Tier 2 inlines
  loads of TOP, never sets, or calls a bump row.
- transform.py's report asserts that no `ThreadUnsafe_` global's index is in `img`. Find the index from the kernel's
  name section or the link map.

### N1 (NON-BLOCKING): FRAME/LIFO across a future's unit holds, given B1

**Lines.**

- `$vs_help` (transform.py:680-691 [V]): main never helps. A worker helps only a pending task not pinned to a named
  worker.
- §2.7 (brief:556): W = 1 on a worker, so a worker's slice never spawns.

**Why it holds.** A worker inside an arm reaches `$vs_help` only through a stage that derefs a pending future. Whether
`purity-infer` admits that is **unknown**. If it does, the helped task opens and closes its own frame above the
arm's, LIFO holds, and wasm has no suspension point that could interleave the two.

**Amendment.** A `try`/`finally` close must restore FRAME on a throw _inside the helped task_. Extend PLAN's
nested-future test to a stage over a file range that derefs a future.

### N2 (NON-BLOCKING): a file that grows or is replaced throws where `slurp` succeeded

The stamp is taken at the def. A log appended between the def and the fold, or a file replaced on a worker's open,
throws the §6 A `IOException`. The un-elided program would have read a snapshot. This is inside the §6 A ruling
(brief:1419-1422, "(A) yes, with the epoch stamp"). The later-world fixture must still include a growing-file case and
pin the message.

### N3 (NON-BLOCKING): elide only regular files

U2.4's test list (brief:1352) has "a pipe" answering `IOException`. But `(slurp "/dev/stdin")` or a FIFO succeeds
today, and `fd_pread` cannot read a pipe.

**Amendment.** Elision requires WASI filetype 4 (regular), which `wasi/fd-filetype` reads at
`program_runtime.vs:21256-21262` [V]. Anything else keeps the `slurp`. Do not throw on a pipe the original program
reads. Change the test to "a pipe is not elided and reads as `slurp`".

### N4 (NON-BLOCKING): per-thread fds and path resolution

**Lines.** vs-mesh gives every thread an identical WASI with `/` preopened (vs-mesh:122-131 [V]). `wasi/open` and
`slurp` resolve through each preopen in turn (`program_runtime.vs:20976-20979`, `:21207-21208` [V]).

Within one run, every thread resolves the same path to the same file, and the stamp's ino catches a race that does
not. Two points remain:

- Each worker's fd must close in the slice's `finally`.
- The stored `path` is the string `slurp` was given, not re-resolved against another host's preopens. The CLI's
  `--dir .::/` and vs-mesh's `/::/` map a relative path differently, but that is across hosts, never within a run.

### N5 (NON-BLOCKING): copy-out of a line view over a file range

Brief:349 says "a view over a file range copies its bytes out before anything crosses a thread". The line view
(§2.4) is a type over a STRING_LEAF, so no view over a window ever exists.

**Amendment.** Restate the sentence: if `lines` or `text` escapes, the whole range is materialised by B4's stamped
read into one STRING_LEAF, and the view is made over that. No other copy-out path exists.

## Scoreboard

This is a review: it moves no ratchet number. Bridges are 0 → 0 and `src/vs` JS lines 0 → 0 (rule 16's zero check,
unchanged; no JS written). The probe is a `.wat` file under `u2/reviews/`; its Python driver ran from the scratchpad
and is not kept.
