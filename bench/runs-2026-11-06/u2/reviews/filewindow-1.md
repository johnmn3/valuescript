# U2.0 item 7 — the file-window scratch, skeptic 1 of 2 (rule 12 and the memory model)

Written 2026-11-06, about 7:00 PM ET. Static review only: no build, no rig, no run. Every citation below was read in this
session. "B" = the brief `docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md`; "PLAN" =
`vs/bench/runs-2026-11-05/cspeed/PLAN.md`; "PR" = `vs/src/vs/kernel/wasm/program_runtime.vs` (installed pair
3261508d85821993's source); "MM" = `vs/docs/memory-model.md`.

Under review: B:336-353 (byte sources, the file range), B:355-359 (windows as locals), B:498-531 (§2.6), B:1336-1356
(U2.4's change list and tests), PLAN:85-183 (§2.A), MM:137-144 and MM:146-200 (rule 12's clauses, THE TALLY).

## Verdict: SOUND-WITH-AMENDMENTS

The core idea passes rule 12: the source is `[path stamp off len]`, never an fd or an address (B:338-340), so the
_value_ that crosses threads names no scratch; the window sits in a PSCR run that every existing walk treats as foreign
(PLAN:104-108), so the tally, the epoch and the free lists never learn of it (MM:144). But as written the design does not
yet satisfy 12(c) and 12(d) on several concrete paths, and one claim (B:345, "masked loads" answer the short read) is
wrong against the code. Items 1-9 are BLOCKING for U2.4's freeze; 10-12 are NON-BLOCKING. All are fixable inside U2.4's
change list ("core.vs, plus any port row the window needs", B:1338); none needs a kernel-source change.

## Items

### 1. BLOCKING — two live frames on one thread against a single-FRAME check

- B:343-344 makes the window "a PSCR frame under the FRAME/LIFO check"; B:500-503 makes the F5 table a PSCR frame too.
  The 1BRC arm holds both at once (B:631-635: the window scan and the F5 probe in the same per-row branch).
- PLAN:137: "Every `vs.ThreadUnsafePscr/*` row traps unless the table it is given is the current FRAME." If the window's
  frame is opened inside the table's frame, every F5 row traps on the next row; if outside, every window row does.
- **Amendment:** one PSCR frame per fused-arm invocation owns both. Its header records the window (base, cap, valid,
  carry) beside the table; the window is placed at `open!` at a fixed capacity _before_ the table area, so table growth
  (PLAN:131-134) never moves it. The FRAME check then holds unchanged. State this in §2.2 and in U2.4's change list.

### 2. BLOCKING — growth's run reuse can hand a live window to a nested frame

- PLAN:132: "On overflow, reuse the first chained run that is large enough." PLAN:138: a nested inline mesh task
  (`$vs_help`) opens and closes inside its parent's frame.
- A worker helping inline opens a nested frame while its own window is live; if that nested table overflows and the
  "first chained run large enough" is the run holding the parent's window, the parent's bytes are overwritten under it —
  a window that outlives the memory it names.
- **Amendment:** reuse may pick only a run that holds no open frame (no saved RUN in the frame chain names it); state
  it in PLAN §2.A's growth rule and test it with a nested-help fixture under a live window.

### 3. BLOCKING — a line straddling a refill reads the previous use's bytes (12(c))

- B:356: line windows are `[base lo hi]`, i64 locals of the fused loop. B:1350 tests "a UTF-8 name crossing a block
  boundary", so a partial line must survive the next `pread!` — but the next `pread!` overwrites the window, and rule
  12(c) (MM:141) requires each use to fully overwrite before any read.
- **Amendment:** specify the carry: before each refill the unconsumed tail `[lo, valid)` is `memory.copy`'d to the
  window base and the read lands after it; no window local is live across a refill except the re-based carry; a line
  longer than `cap` deopts (B:577) rather than growing the window mid-arm. The carry bytes are then "written by this use"
  in 12(c)'s sense.

### 4. BLOCKING — the short read: masking hides it, and nothing throws

- B:345-346 answers the short read with masked SWAR loads. That keeps stale bytes from being _read_, but the answer is
  then silently truncated, which B:1352-1353 forbids ("answers the stamp's `IOException`, never stale bytes").
- No thrower exists today: `f_wpread` (PR:21232-21252) breaks out on a nonzero WASI errno (PR:21248) and on a zero count
  (PR:21249) alike and answers `got`. An I/O error, an EOF, and a file shortened after the open are indistinguishable.
- **Amendment:** the file source computes `expected = min(cap − carry, off + len − pos)` (with `off + len ≤
  stamp.size` checked at creation) and throws `IOException` naming path, stamp, pos and got when `got < expected`. The
  WASI errno must be surfaced (a distinct answer from the pread row, a port-row change B:1338 allows). The window's valid
  count is `carry + got`, never the requested n. Masking (item 5) is then a second line, not the guard.

### 5. BLOCKING — the masked 8-byte load still touches bytes past the valid count, and maybe past the run

- An 8-byte SWAR load at the tail physically loads up to 7 bytes past `valid`: stale bytes (a 12(c) read, literally) and,
  if the window ends at its run's end, bytes of the next region or past linear memory near the 2 GiB ceiling (B:1399,
  `program_runtime.vs:79` per B) — a trap or a racy read of another thread's region.
- **Amendment:** (i) the window reserves ≥ 8 bytes of slack before its END, inside the frame; (ii) the mask applies to
  the _match bitmask_ (bytes ≥ valid can never report a match), not only to the loaded word — zero-filling the word
  would make a search for byte 0 match; (iii) MM's 12(c) reading gains one line: a masked lane of a load whose result
  never depends on it is not a read. If the second skeptic rejects (iii), the tail is a byte loop.

### 6. BLOCKING — the stamp must be read from the opened fd, and bracketed

- B:341: "opens its own fd and checks the stamp" — it does not say how. `path_filestat_get` (PR:646) checked before
  `wasi/open` passes a rename between the two; only `fd_filestat_get` (PR:644) on the opened fd binds the stamp to the
  bytes read. Today's `f_wsize` (PR:21222-21230) reads only size (@32); the stamp needs dev (@0), ino (@8), size (@32),
  mtim (@48 of the WASI filestat).
- A write after the open that keeps size and lands within mtime granularity is undetectable by any stamp. That is a
  limit, not a defect, but B does not name it.
- **Amendment:** stamp = `fd_filestat_get` on the fd, at creation (main) and at each thread's open; re-check after the
  thread's last `pread!` of its range and throw on any difference; write the same-size/same-mtime limit into §6 A's
  ruling text and the `IOException` doc.

### 7. BLOCKING — the deopt rerun re-reads a source declared not replayable

- B:353: "A file range is not replayable." B:577-582 and B:646-647: any worker deopt makes main rerun "the original form
  as written", justified by "Purity is proven, so the rerun is unobservable" (B:582). Under the def elision (B:1340),
  the original form is `(slurp file)`, which reads whatever the file is _now_.
- **Amendment:** the rerun path re-checks the stamp first and throws by name on mismatch (the lane default, B:1420-1422);
  B:582's purity sentence gets the I/O exception. A fixture: deopt after the file changes.

### 8. BLOCKING — the escape rule is a deny-list; it must be an allow-list

- B:357 lists the escapes (map key on insert, a store, a return, a non-inlined call). It omits: a thrown exception
  built from a window (`ex-info` data, a message `str`), a closure capturing window locals, a `recur` carrying a window
  across a refill (item 3), and partials handed to main on deopt.
- Rule 12(b) (MM:140) needs that _nothing_ names the window; the backstops (PLAN:145-149: `tally_hold` d=0,
  `tally_permanent`, `eve_region_bind`) catch only a scratch address that becomes a value word, not a leaf that adopts
  bytes by reference.
- **Amendment:** invert it — a window is used raw only by the inlined primitive reads of the arm (scan, compare, hash,
  parse, the F5 key copy); every other use materialises through `bw-view`, and `bw-view` copies (`memory.copy` into a new
  STRING_LEAF), never adopts. State it as the rule; the list in B:357 becomes examples.

### 9. BLOCKING — `pread!` writes wherever it is told

- `mm_a` (PR:21435-21436) is "an address operand as the i32 it names" — no window check; `f_wpread` writes `n` bytes at
  it (PR:21236-21247). An `n` larger than `cap − carry` overwrites the table beside the window or the slab.
- **Amendment:** the refill is a `vs.ThreadUnsafePscr` row (FRAME-checked, PLAN:137) that derives address and n from the
  frame header, never a bare `wasi/pread!` call with a computed address in emitted code.

### 10. NON-BLOCKING — the address crosses the pread row as a boxed number

- `f_wpread` takes `addr` as a value operand (`n_icast`, PR:21436). A boxed Long numerically equal to a scratch address
  is the same reading of 12(b) as §2.6's handle (B:524-531), which B already commits to write into MM with Q1 quoted.
- **Amendment:** cite the window in that same MM change; or, with item 9's row, pass the address as an i32 local and box
  nothing.

### 11. NON-BLOCKING — the fd is a per-thread resource with no close path on a throw

- PLAN:171: `try`/`finally` closes the frame. B is silent on the fd: an `IOException` (items 4, 6) or a deopt mid-range
  leaks it on that worker's WASI.
- **Amendment:** the same `finally` calls `wasi/close` (PR:21253-21255). Not memory-model, but the same 12(d) discipline.

### 12. NON-BLOCKING — the scratch bound and `stats` must count the window

- PLAN:98 ("holds an F5 table and nothing else") and the one-region-per-worker bound (PLAN:140-149) predate the window.
  The window's capacity is unstated; `pread!` asks in ≤ 64 MiB pieces and wasmtime 45 answers 65,536 bytes a call
  (PR:21211-21212, MEASURED there 2026-10-25).
- **Amendment:** name the capacity (basis: the 65,536-byte answer), add it plus the item-5 slack to PLAN's bound, amend
  PLAN:98 to "an F5 table and one file window", and have `stats` report it.

## What I could not refute

- The source value carries no fd and no address (B:338-340); vs-mesh gives each instance its own WASI
  (`vs/term/hosts/wasmtime/vs-mesh:12`, `:124-131`, read here), so per-thread opens are real.
- The PSCR run is invisible to the tally and the walks (PLAN:104-108), so the window needs nothing from the tally, the
  epoch or a free list (MM:144) — provided items 1-9 hold.
- 12(d): `close!` restoring TOP (PLAN:136) discards the window with its frame, never adopting it.
