# P4 — the scope close (M1): count, gate, design

Wave 8, unit P4 (`docs/wave8-perf/PLAN.md` §3 P4, on `perfc/wave8-scope`). Branch `perfc/p4-scopes`, cut from
`3bfc095ecd414e0f658367a8ec2f037c592c676c`. Box `vm` (4 cores, Xeon 2.10 GHz), wasmtime 45.0.1, the tree's shipped
pair and `kernel.wasm` (sha256 `b131cc7434c28290…`). Times are US Eastern. Every number has a receipt under
`bench/perfc/runs-2026-11-30/` (`p4-scope-count.txt`, `p4-scope-shapes.txt`).

**Result in one paragraph.** On the four rows the scope close is expensive because it is where each row's boxed
longs die, not because a scope is expensive. An empty close costs ~9 ns; a close that frees one logged box costs
~250 ns on top of the box's ~120 ns allocation. Kept below 65,536, the same four rows free nothing and run 4–11×
faster. Half (a) can only remove the ~9 ns of an empty close. Its hand shape does that (to +0.1 ns), but on the
rows it moves ≤ 1 %, so it misses the bar. Per RUNBOOK's loop step 1 it was **not built**: no kernel edit, no
venue job. Half (b), a per-thread data stack, takes a box that does not escape to ~1–2 ns (hand shape). That is the
same ≈ 145 / 145 / 655 / 2,330 ns floor the rows reach with no boxes at all. It needs one ruling (§4).

## 1. The count — how many scopes an operation opens, and what forces each

### Where the compiler decides

- **A fn body** opens a scope iff its body is not proven pure and the frame has room. `runtime_abi.vs:601` (uni),
  `:756`, `:1177`, `:1373` (the other fn frames), and `wasm/backend.vs:365` (the DSL backend) all read the same
  test: `sc (and (w5-sc-room? …) (not (w5-sc-pure? (ir-body fn) …)))`. The body's scope closes with its value at
  every exit: `w5-emit-sc-close-all`, `jit_wasm.vs:11561`, which is `r.sc (v, s)`.
- **A loop iteration** opens one unless `w5-sc-open?` refuses (`jit_wasm.vs:11342`). A let never opens one
  (`:11348`, L24 R6), and an elided loop or let opens none (`w5-sc-elide?`, `:11328`). A recur closes the
  iteration with the value 0: `w5-emit-sc-close-neutral`, `:11545`, which is `r.sc (0, s) · drop`.
- **The proof** is `w5-sc-pure?` (`jit_wasm.vs:11307`). Pure means a literal, a local, `if` / `do` over pure forms, a
  numeric call that the rung types (`w5-sc-numeric-call?` and `w5-sc-rung-call?`, `:11286–11287`), an F3a memory
  arm, or a pure let, loop or recur. **Every other call is impure**, whatever the callee does (`:11317–11320`;
  `:else false`, `:11324`). An untyped numeric call is impure too, because outside a rung frame it boxes its result
  (`:11281–11285`).
- **The kernel side.** An open is a depth bump (`tally_scope_open`, `tally.vs:2797`, THE LAZY SCOPE). A scope
  materializes at the first block it must own: a frame push and its log opened (`tl_scope_mat`, `:2825`). The
  close is `tally_scope_close` (`:3651`):
  - an immediate value (`tl_desc` answers 0, `:391`) costs the toss alone;
  - a block value costs a hold, the toss, a keep into the parent and a drop.

  The toss (`:3506`) is a few global reads when the scope never materialized. When it did, the toss closes the log
  LOST (frees every logged block no holder took, `tl_close_to`), frees the keep block, and may flush.

### Per operation, the four rows (`bench/perfc/prim_rows.clj`, n = 100,000)

| row | scopes opened per op (static, from the rules above) | what forces each |
| --- | --- | --- |
| closure-call | 2: the loop iteration · `g`'s body | `(g i)` is a call (impure); `(+ x k)` on an untyped param boxes (impure) |
| hof-call | 2: `apply-f`'s iteration · `f1`'s body, reached through `g` | `(g i)` is a call; `(+ x 3)` untyped. A *direct* `(f1 …)` costs 2.1 ns, so the analyzer inlines it there |
| protocol-mono | 2: the iteration · `T1`'s `pm` body (a closure frame, `clo-d9…` in the stacks) | `(pm t i)` is a call; `(+ x k)` untyped. The dispatch rows (`rt-ptab-call2`, `clo-invoke2`) are kernel WAT and open none |
| kw-lookup | 1 in the program, plus the core defns on the get path, each a compiled uni frame (`prog--get--2`, `-c2-get3`, `prog-h-ident-key?`) | `(:b m)` is a call. Whether each core frame opens a scope is inferred from the rule, not counted in the module (the linked module's shared memory makes `detranspile` refuse it) |

**What actually costs** is measured, not inferred. Probe `bench/perfc/p4_scope_count.clj`; receipt
`p4-scope-count.txt`. It runs the prim_rows rows verbatim, plus each row with every number kept below 65,536 (no
boxed long anywhere). Columns are per operation; the tally's counters are read with `VS_TALLY_STATS=1`:

| row | ns/op | blocks freed /op | lost-attempt frees /op | same row, all numbers < 65,536 | freed /op |
| --- | ---: | ---: | ---: | ---: | ---: |
| closure-call | 1,587 · 2,035 | 1.34 | 0.34 | 143 · 147 | 0 |
| hof-call (through `g`) | 1,347 · 1,666 | 1.34 | 0.34 | 145 · 164 | 0 |
| protocol-mono | 1,937 · 1,902 | 1.34 | 0.34 | 654 · 673 | 0 |
| kw-lookup | 2,999 · 3,581 | 0.66 | 0 | 2,328 · 2,486 | 0 |

Two runs, each row once: the ns are single readings and vary by up to 28 %; the counts are exact and equal in both.

The blocks are the boxed longs (M4): `i` once it passes 65,535 (34 % of the iterations at n = 100,000), the
callee's answer, and `acc` (past 65,535 after ~360 iterations). Each is made inside a scope and freed by that
scope's toss, or kept into the parent and freed by the parent's toss. That is why PLAN §2 finds the close on 60 %
of protocol-mono's samples, with the toss (function[923]) on 49 % beneath it (`w8-stacks.txt`). The close is where
the box dies.

## 2. Half (a) — gated by hand, not built

Hand shapes are in `bench/perfc/p4_scope_shapes.py`, a tooling rig in the kernel rigs' form. The host is the
wasmtime CLI with `--preload env/k/leg`: the shipped `kernel.wasm` plus a one-call leg layer, as the compiled frame
reaches the kernel (program → `leg:r.sc` → `tally_scope_close`). Each arm's loop runs inside wasm and is timed by
WASI's clock. Below: ns an iteration over the empty loop, receipt `p4-scope-shapes.txt`.

| arm | shape | ns over the empty loop |
| --- | --- | ---: |
| A1 | today: `r.so` · `r.sc(immediate)`, nothing logged | 7.9 – 12.3 |
| A2 | (a)(ii): depth bump; at the close, 4 global reads and a branch, no call | −0.01 – 0.00 |
| A9 | one box allocated, no scope (the allocation alone, never freed) | 124 – 136 |
| A3 | today: a scope whose form makes one box and lets it go | 373 – 418 |
| A10 | the same with a raw `alloc_block 3` (no CID stores): the box's stores cost nothing | 378 – 391 |
| A4 | today: two boxes | 610 – 705 |
| A8 | today: a box that escapes, kept into the parent and freed by the parent's toss | 738 – 757 |

Ranges are over the three passes of `p4-scope-shapes.txt` (n 2,000,000, best of 5 an arm, one process an arm,
10:04–10:05 ET, load 1.2–1.9 inside the box lock).

- **(a)(i): a call whose callee is proven to allocate nothing and answer an immediate opens no scope.** On these
  four rows the callee is never known at the call site. It is a closure in a local, an fn passed as an argument, a
  protocol dispatch, or core `get` (which answers whatever the map holds). And none of the callees' bodies is pure
  (each boxes past 65,535). Where the callee is known and pure, the analyzer already inlines it (`hof-small`:
  2.1 ns). **Expected: 0 on all four rows.**
- **(a)(ii): an immediate close of an unmaterialized scope, decided inline.** The hand shape takes the close from
  A1's ~9 ns to A2's ~0. On the rows it fires only where the scope logged nothing:
  - closure, hof and protocol: the callee's close in the ~65 % of iterations where `i + k` stays below 65,536,
    about 6 ns of 1,347–1,937;
  - kw-lookup: perhaps the core frames' closes, ≤ 27 ns of 2,999;
  - never the iteration's close, which logs `acc`'s box.

  **Expected: ≤ 1 % on each of the four rows.** On the all-small variants it would be ~18 ns of 143–145 (≈ 13 %).
  Implementing it means exporting the tally's per-thread depth, read-mask and floor globals as an ABI change, adding
  an emitter lowering, and a kernel rebuild.
- **Bar:** the close's share of protocol-mono, closure-call and hof-call below 10 %. **Not reachable by (a).** The
  share is the boxes' allocation and free (A3 against A1: ~40× an empty close), and (a) touches neither. Per
  RUNBOOK's loop step 1 ("if the hand shape does not hit your bar, the change will not either — stop and report"),
  nothing was built.

## 3. Half (b) — the per-thread data stack: design and hand measurement (not landed)

**Shape and lifetime of the per-thread state.**
- Three `ThreadUnsafe…` globals of the kernel instance: `ThreadUnsafe_DS_BASE`, `_SP` and `_LIM`. They describe a
  region the thread claims at its first scope (`claim_region`, 1 MB). On overflow a site falls back to counted
  allocation, today's path: never a trap, never a wrap. This is the ZH design's rule.
- **Open:** the frame saves `SP` in the scope's own local (the handle the frame already reserves, `w5-sc-k`); no
  kernel call.
- **A temporary** (first the number box; later a small literal) is built by bumping `SP`. Its builder writes every
  field (rule 12 (c); never zeroed).
- **Close:** `SP` is restored with one store.
  - The answer returned to the caller's scope slides down to the closing scope's base: one 32-B copy, `SP` left
    above it (A11). The caller's scope now owns it.
  - A loop's carried value lives in a fixed cell of the carry scope, overwritten in place by each recur.
- **A throw:** the catcher restores the `SP` it saved, as the toss pops the chain today.
- The memory belongs to its thread for the thread's life. Nothing about it is known to the allocator, the tally, the
  epoch or a free list (rule 12 (d)).

**What escape costs.** A data-stack value escapes when anything would count it: a store into a block (`tally_hold`
/ `tally_store`), an atom's write, an in-place frame-slot store (memory-model §"In-place frame stores are
invisible"), a raw keeper (an intern, a cache), a closure capture, or a post to another thread.
- **The check:** one unsigned range compare against this thread's `[BASE, LIM)`, at the hold.
- **The promotion:** a copy into a fresh counted block, already in eve shape (the persistent-scratch ruling: "zipped
  into place"). It costs today's box, about A8.

So an escaping temporary costs what it costs today plus one compare; one that does not escape costs ~1–2 ns
instead of A3's ~380. The work is in the choke point:
- `tally_hold` answers 1/0 today and must answer the word to store. Its callers must store that word: 121 hold/store
  call sites in the kernel modules (program_runtime 60, tally 34, boot 12, hamt 4, vec 4, eve_core 3, closures 2,
  bnd 1, vars 1). hamt.vs is agent P5's; it is to be coordinated, not edited here.
- The emitter's frame-slot lowering must promote.
- Every raw keeper must promote.

A stack address that reaches a counted store unpromoted is a use-after-free. So the backstop is the same trap the
persistent scratch keeps (memory-model.md: "the scratch backstop traps one that reaches a counted store").

**Hand measurement** (`p4-scope-shapes.txt`):

| arm | shape | ns over the empty loop |
| --- | --- | ---: |
| A5 | one box bumped and released with one store | −0.45 – −0.38 (≈ 0) |
| A6 | two boxes | 1.9 – 2.5 |
| A11 | a callee's box returned to the caller's scope (a slide down), then released | 13.8 – 14.3 ¹ |
| A7 | a box that escapes, copied out to a counted block and kept into the parent | 750 – 817 |

¹ A11's slide is wasmtime's `memory.copy`, a host libcall for 32 bytes. The emitted slide would be four `i64` moves,
A6's cost class; not re-measured.

**What it would buy on the four rows.** Every box these rows make is a long that dies within the operation or is
carried by the loop. With (b) they cost what the same rows cost with no boxes at all, plus 1–2 ns a bump:

| row | today | with (b), the no-box floor (count probe) | JVM |
| --- | ---: | ---: | ---: |
| closure-call | 1,587 | ≈ 145 | 18.9 |
| hof-call | 1,347 | ≈ 147 | 17.2 |
| protocol-mono | 1,937 | ≈ 656 | 5.2 |
| kw-lookup | 2,999 | ≈ 2,330 | 6.7 |

What remains is not the scope's:
- the closure / fn-value invoke, ~140 ns;
- the protocol dispatch, ~650 ns (M5c);
- the generic `get` path, ~2,300 ns (M5a).

On these four rows (b) and P3's 31-bit immediate buy the same thing, because every box here is a number. (b) also
reaches temporaries that are not numbers (literals, records); P3 does not. That reach is not measured here.

**Rule 12 and the ZH ruling, against (b).**
- (a) `ThreadUnsafe…`, never shared or published: holds.
- (c) fully overwritten before any read, never zeroed: holds.
- (d) thrown away by its thread, never adopted by the allocator or the tally: holds; escape is a copy.
- John's 2026-11-24 15:16 ET ruling (fully thread-local unless a site says otherwise): holds; a promotion precedes
  every cross-thread post.
- **(b) "holds no value and is never reachable from one" does NOT hold.** A data-stack box is a value word in the
  locals, arguments and returns of the frames inside its scope. The ZH arena design keeps the same backstop: "no
  arena address ever becomes a value word". This is the one point the design needs ruled.

## 4. The ruling needed from John (yes / no)

May a scope's per-thread data-stack address be a value word in its own thread's frames inside that scope
(arguments, locals, returns), provided every counted store, atom write, frame-slot store, keeper, capture and
cross-thread post first promotes it by copying it into a counted block?

## 5. Not done

- (a) is not built (the gate above); no kernel edit, no probe pair, no venue job.
- (b) is not built (design and hand shapes only, as the brief orders).
- The exact scope count of the core frames on kw-lookup's get path is inferred, not counted in the module.
- The ~120 ns of one 32-B allocation (A9) is M8's and is not attributed here.

## 5. The ruling and the landing design (eve-release, 2026-12-06)

**Ruled.** §4 is answered yes: John, 2026-12-06 7:13 PM ET — the arena is allowed (PLAN.md §0's note under "Refused"),
for temporaries the analyzer's escape analysis (ESC, analyzer.vs) proves local, freed at scope close, with anything that
escapes on the counted path.

**Where the promotion lives: at the escape EDGE, not at the 121 stores.** §3 put the check in `tally_hold` and asked every
caller to store the word it answers. The landing keeps that choke point, `tally_hold_w` / `tally_store_w` (kernel
thread_word.vs THE DATA STACK). It also makes the old sites SAFE without moving them, so no site has to move for
correctness:
- the region is marked foreign as a scratch run is and tagged `'DSTK'`, so `tl_desc` answers 0 for every temporary;
- an unmoved `tally_hold` / `tally_store` / `tally_permanent` / region bind that meets one reaches `_pscr_backstop` and
  TRAPS (eve.vs: the backstop accepts `'DSTK'` beside `'PSCR'`).

A temporary that reaches an unmoved store is therefore a loud trap, never a use-after-free. The frame lowering promotes at
every edge out of the scope that made a temporary: a return (before `r.sc` keeps the answer), a store, a capture, a post,
or a call ESC does not see into. That is `rt-ds-escape`: one range compare, plus a copy when the value is a temporary. A
kernel site moves to `tally_hold_w` only to let temporaries INTO that core operation unpromoted, one site and one pin at
a time. hamt.vs's sites (P5's file) are left for last, in their own commit.

**Landed so far (source, not built; branch p4-local):**
- 24a9824c41, kernel: the region (`tally_ds_mark` / `_box` / `_release`), `tally_ds_in`, `tally_ds_promote`,
  `tally_hold_w`, `tally_store_w` and the backstop tag. Appended last; no index moves.
- e6ab4753ad: the `vs.core/rt-ds-*` rows (program_runtime.vs, appended last) and test/vs/dstack_test.vs, including the
  NEGATIVE pin that an escaping temporary is promoted and survives the bumps written over its old bytes.

**Next:**
1. The frame lowering (jit_wasm.vs): a scope ESC marks as holding non-escaping number temporaries saves `tally_ds_mark`
   in the scope's local (`w5-sc-k`) and releases at the close. Its boxes take the data-stack box, and its escape edges
   take `rt-ds-escape`. The ESC side adds a per-binding "number temporary, local" class beside THE UNSHARED CELL.
2. Then one hot kernel site at a time (vec conj's leaf store, the atom commit), each with a pin.
3. A pair is needed for every step. Gate (§2): A5 / A6 in a real frame, and the four rows' closes below 10 %.

## 6. What is built (2026-12-22)

`../memory-model.md` §"THE DATA STACK — the arena as built" is the record. In short: the region, the promote and the
backstop of §3 are in the kernel; literals' items and keys' leaves use it, as runs one row takes and gives back; number
boxes, which §3 measured, are not in it, because their choke point (the hold and store sites of §3) is not migrated.
