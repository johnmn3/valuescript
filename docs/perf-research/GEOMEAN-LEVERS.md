# From ×22 to ×0.81 — every lever found, with its measured share

> DRAFT-PENDING: §2, §3, §5 and §6 hold placeholders until the re-profile and the hand gates on main are in. §4 (the
> levers) and §7–§9 are complete.

Bench seat, 2026-12-02. John, 12-02: "your job here is to find all the ways to bring that global geomean down between
10 and 100x across the board" — "the global fixes that get us global wins, as well as medium and micro wins."

This is the input to `OPTIMIZATION-IMPL-PLAN.md`: the levers, what each one's rows spend on it today, what would be
left, what it depends on, and what needs a ruling. Nothing here was built. A number is a measurement or it says
"unknown until measured".

## 0. The result, on one page

**Where it stands** (§2): native ×22.3, wasmtime ×28.2 on main 82d7f54737 with the rows fixed. After Perf-C's views
landed (main 87094f05d3): MAIN_AFTER_VIEWS.

**Three facts decide the plan.**

1. **Compiled code is already at the JVM.** Nine rows are at or under ×1 on native (typed loops ×0.8–×1.0, direct
   calls ×0.03–×0.4). Nothing in the backend needs replacing.
2. **Everything over ×1 is the runtime, and it is slow in two different ways.**
   - *Taxes*: work every trip into the runtime pays whatever the operation is — the scope and the tally (on the
     stack for 30–84 % of nearly every slow row), a boxed number at every loop carry past 65,535, generic equality on
     two small integers, a function call around every kernel memory load, allocation and free bookkeeping.
   - *Paths*: the generic route an operation takes where the JVM has a load or a compare — `(first l)` is half
     equality probes, `(next s)` allocates and SHA-seals a list root, `.charAt` walks the string from byte 0,
     `swap!` proves by seven byte-wise compares that its fn is `+`, a multimethod call applies its dispatch fn
     through the generic apply path, a record that must exist is a sealed hash map.
3. **Taxes alone do not reach the target; taxes plus paths have a ceiling under it.** If every tax below were FREE
   the native geomean would be about CEIL_TAXES; with every family path free as well, about CEIL_ALL (§5; these are
   ceilings — what is left if the named frames cost nothing — not forecasts). ×0.81 is inside the envelope only if
   the paths are replaced, not tuned: the hand gates (§6) show what a replaced path costs today where one can be
   written by hand.

**The order the evidence supports** (detail in §4):

| order | lever | kind | rows it moves | needs a ruling? |
|---|---|---|---|---|
| 1 | T1 numbers stay raw across loop carries and call edges | tax, emitter | 8 rows by 14–40 %, and it empties the scope on them | no (PLAN §0: "zero boxing") |
| 2 | T2 a scope that holds nothing costs nothing | tax, emitter + kernel | every row an iteration or callee builds nothing: 34–75 % of four, then all of T1's | no |
| 3 | T5 small-integer equality never enters the generic equality | tax, core.vs + emitter + runtime | 8 rows by 13–48 % | no |
| 4 | T4 kernel loads without a call | tax, kernel / native build | 18 rows by 4–35 % (a ceiling: the load stays) | no |
| 5 | the family paths P2–P9, each behind its hand gate | path | one to three rows each, by 50–98 % | three of them (§7) |
| 6 | T3, T6 the tally's and the allocator's own bookkeeping | tax, kernel | 16–22 rows by 5–27 % (ceilings) | one (the batched flush) |

**For John to rule on** (§7): seal at the crossing (P5); the batched flush as the default; a raw long argument past a
run-time type guard (protocol calls); a def's value read without a hold; in-place `assoc` for a sole holder; native
first when the build is cheap (the interpreter tier, `INTERPRETER-TIER.md`).

## 1. Method, and what a number here means

- **Profiles.** `perf` on the warm native engine, one operation at a time: all 31 rows and 19 gates, 2,000–4,300
  samples each, DWARF call graphs, every frame named (`bench/perfc/runs-2026-12-02/prof/README.md`; tree 82d7f54737,
  the rows as fixed). A **share** is the fraction of a row's samples with a lever's frames on the stack: what the row
  would save if those frames cost nothing. It is a CEILING. Shares overlap and must not be added; §5 unions them.
- **Analysts and skeptics.** Seven analysts, one per mechanism family, each reading the profiles, the emitted C of
  the row and the source, proposed 53 levers with a share per row. Seven skeptics then re-ran every share, opened the
  cited lines, and checked each lever against the memory model (rule 12, `docs/memory-model.md`), rule 11 (thread
  safety under the auto-parallel runtime) and John's rulings in `docs/wave8-perf/PLAN.md` §0. Every share
  reproduced. Verdicts: 7 confirmed, 42 adjusted (a share narrowed, "removes all" corrected to "part", a missing
  dependency named, a lever found already landed), 3 unsupported, 1 against a standing ruling. This document carries
  the adjusted form.
- **Removes.** *all* = the frames vanish for those rows; *most* = a fast path with a guard left; *part* = some of
  the frames' work must still happen, and how much is unknown until measured.
- **A correction to this seat's own matrix**, found by two analysts independently: its "SHA/seal" column matched an
  unnamed runtime range whose label contains `pm_defer_seal` — the guarded row wrappers (`pg_*`: `pm_enter`, a
  try-table, `pm_leave`), not SHA. Real sealing: vec-assoc 55 %, record-new 29–31 %, alloc-map2 28 %, list-walk
  14 %, map-assoc 5–7 %, atom-swap 1–2 %. `matrix.tsv` is corrected; statements made from the wrong column
  ("SHA is 43–58 % of the construction rows, a third of `swap!`") are withdrawn.

## 2. Where it stands

FIXED_BASELINE_TABLE

## 3. Where the time is

The op × mechanism matrix (`runs-2026-12-02/prof/matrix.tsv`), slow rows only; % of the row with the mechanism on the
stack (columns overlap):

MATRIX_TABLE

Read across: the tally is the widest column; scope close alone is a third to a half of most rows; boxing and generic
arithmetic are 10–20 % on the rows whose accumulator passes 65,535; the keystream shim is 10–35 % wherever the
runtime reads headers or strings; generic equality is 15–48 % of the rows that go through core's predicates.

## 4. The levers

### 4.1 Taxes — paid by many rows

**T1 — numbers stay raw across loop carries and call edges.** *emitter* · PLAN §0.1's U1, not yet built.
- Today: a loop's accumulator is a raw i64 only while every operand of its fold is a kind the rung knows
  (`jit_wasm.vs` `w5-rung-fold-mt` 3598–3603, `w5-rung-call-mt` 3604–3631). One call of unknown result kind —
  `(nth v i)`, `(get m k)`, `(:a r)`, `(pm t i)`, `@a` — boxes the accumulator: `num-add/2` → `n_arith` → `mk_lng` →
  `alloc_block` once the sum passes 65,535, then `leg:r.cy` (keep the new box, drop the old), then the scope close
  frees the old box through the zero queue.
- Lever: keep the carry in an i64 local; unbox the unknown operand behind a guard, leaving to the boxed body when it
  is not a long.
- Share (box + generic add): vec-nth 17–18 %, protocol-bi 15, protocol-mono 13–14, record-field 14, kw-lookup
  13–14, map-get-int 6–9; plus the keep-set of the number, `leg:r.cy`: vec-nth 22, kw-lookup 19, record-field 18,
  protocol-mono 14, protocol-bi 12, map-get-int 7. With no box born the iteration frees nothing, which is what lets
  T2 apply to these rows.
- Removes: most (a typekey load and a guard remain per iteration).
- Not reached by it: vec-reduce and atom-swap (`+` passed as a value into core's `reduce` / `swap!`), and the
  second `r.cy` of list-walk and vec-seq-walk, which keeps the seq.
- Dependency the skeptic found: the existing guarded frame tests ONCE at entry and picks one of two whole bodies
  (`jit_wasm.vs` 3436–3446); a mid-loop exit to the boxed body with live bindings is new machinery.
- Measured bound: on the wasmtime leg with every number under 65,536 the rows free 0 blocks an operation and
  protocol-mono goes 1,937 → 654 ns (`origin/perfc/p4-scopes`, docs/wave8-perf/P4-scopes.md); gate `nth-acc-small`
  (§6).
- Rule check: none broken; "zero boxing for any numbers" is John's.

**T2 — a scope that holds nothing costs nothing.** *emitter + kernel-tally*
- Today: a loop iteration opens and closes a scope unless `w5-sc-pure?` proves it pure (`jit_wasm.vs` 11621–11641),
  and that proof accepts a call only as a rung-typed numeric call or a memory arm — every other call is impure
  (`:else false`). An EMPTY close is three calls that are not inlined (`leg:r.sc` → `tally_scope_close` → `tl_desc`
  + `tally_scope_toss`; `tally.vs` 3651–3676, 3506–3530): a memory load, about six global reads, a store.
- Share (`leg:r.so|leg:r.sc|rt-scope-open-mark`): lazy-map-reduce 84 % (already ×0.4), aset-long 74.5, aget-long
  61, kw-eq 34 — the rows that build nothing today. Once T1 lands, the same legs on the rows it empties: vec-nth 44,
  protocol-mono 47, record-field 33, kw-lookup 31, map-get-int 25, str-concat 56.
- Three ways, cheapest first:
  1. kernel only — test "did this scope ever materialize" before the `tl_desc` call and the memory load;
  2. emitter — an inline empty-scope path (open = a depth bump, close = a compare);
  3. emitter — more purity proofs: an inline typed-array read or store, a runtime row that builds and holds nothing
     (`identical?`), a callee proven pure per form.
- Removes: all where a proof fires; most otherwise.
- Skeptic's cautions: aget's scope is opened *marking* (it sets a read-floor bit every open), so the inline close
  must clear it; aset's scope is not a marked one and has a different cause that nobody read; lazy-map-reduce's fold
  runs through closures no proof covers. The read floor must hold (`docs/memory-model.md`).
- Refused route: a per-thread data stack for scope temporaries (PLAN §0: an arena).

**T3 — the tally's own bookkeeping.** *kernel-tally* · ceilings; the removable part is unknown until measured.
- `tl_desc` (tally.vs:379), the descriptor derivation: 10–17 % of 22 rows (protocol-mono, multimethod, protocol-bi
  17; vec-seq-walk, vec-nth 16; alloc-vec2, map-assoc 15). One box's life derives its descriptor from about eight
  entry points. Lever: derive once per operation. A descriptor kept in a shared queue entry needs its rule-11
  argument written.
- The flush at every materialized toss (`tally_flush` → `tl_flush_round`): alloc-vec2 35 %, vec-nth 27,
  protocol-mono and -bi 20, record-field and vec-assoc 19, kw-lookup 18. Batched mode exists behind
  `VS_TALLY_FLUSH=batched` (tally.vs:2091–2105), opt-in "for measurement"; the share includes the frees themselves
  (8.3 of protocol-mono's 19.6), which stay. **Needs John's answer** (operator question 1,
  bench/runs-2026-11-05/b1/PLANS.md) before it is more than a measurement — and the measurement needs no build.
- The keep-set (`tally_keep_set`, tally.vs:3253–3276): confirmed; only matters for carries that are real structures
  once T1 lands (alloc-vec2 20 %, alloc-map2 6, list-walk, vec-seq-walk).
- The scope log (`tl_log_note|tally_log_close|tl_close_to`): vec-nth 15 %, map-assoc 13, protocol-mono 12,
  record-field 11, alloc-vec2 10 — found by a skeptic; no lever owns it yet.

**T4 — kernel loads without a call.** *kernel-other, or the native build*
- Today: every kernel data load is `ks_load8/32/64` (ks.vs:360–382): load, test the global `KS_ON_G`, return the
  raw word when encryption is off; `ks_load64` is two `ks_load32` calls. On native it is a real call from 192
  emitted C files (no link-time optimization: `vs-aot.c:891`).
- Share (`^ks_(load|store)`): char-scan 35 %, list-walk 15, map-get-int 14, kw-eq 13, kw-lookup 12, record-field
  11–12, str-concat 11, vec-seq-walk 10 … 18 rows.
- Removes: part — the load and its cache miss stay; the split is unknown until measured. On char-scan most of the
  loads go away with P7 (the string walk), not with this lever.
- Three ways: a plain load selected at emission when encryption is off (both engines; must still hold for a domain
  that turns the keystream on after boot); `static inline` in the emitted C; link-time optimization (T7).
- Gate owed: an always-inline build measured on char-scan and kw-eq.

**T5 — equality on small integers never enters the generic equality.** *core.vs + emitter + program_runtime*
- Today: `=` in test position is rewritten to `values-equal` (`program_runtime.vs` `sv_fix_test` 13343,
  `sv_eqname` 13383–13393) → `eqv_raw` → `eqv_m`, which runs the collection ladder — `lzfam_p`, `arr_kind`,
  `seqkind`, `mapp`, each twice — before any scalar test. Core's own predicates pay it on every call:
  `(= (type-byte c) 18)` in `prog--nth--2` (core.vs:5307), `(= 1 (js/kr.runtime_atom_p x))` in `-atom?`
  (core.vs:3523), `(= (lazy-tag x) 1145259090)` in `prog-h-reduced?` (core.vs:7397; that constant is over 65,535, so
  each test also allocates a box).
- Share (`values-equal` alone, the floor the skeptic recommends): list-walk 35.5 %, char-scan 29, map-get-int 25,
  vec-seq-walk 18, vec-conj 15.5, atom-swap 15, vec-reduce 13, multimethod-call 5. With the char compare
  (`num-equals/2`) char-scan is 43–48 %.
- Three ways, cheapest first:
  1. core.vs source only, on the fast loop — respell the hot predicates on rows that answer a canonical boolean
     (the `rt-int32?` pattern, core.vs:1683);
  2. program_runtime — a front door in `eqv_m`: two distinct immediates are unequal before the ladder;
  3. emitter — `=` against an integer literal as a raw compare when the other side is a known raw scalar.
- Removes: most for integer compares. NOT established for chars: `eq_raw`'s own comment says a char read from a list
  node may be a distinct block with equal bytes, so a pointer miss does not prove inequality.
- Also here: `map-get-int` calls `prog-h-ident-key?` on every get (26.5 % of the row) — an integer key can skip it.

**T6 — one straight-line allocate and free.** *kernel-alloc* · ceiling, removes part.
- `alloc_block|free_block_off` inclusive: map-assoc 30 %, vec-nth 23, alloc-vec2 22.5, protocol-mono 20.5,
  record-field 17. The bookkeeping the lever targets (`tl_log_note`, `track_alloc_bump`, `tl_forget`, `page_of`,
  twice-derived page and descriptor): 19–24 % on alloc-vec2, record-new, str-concat, vec-nth, map-assoc.
- Where the block is a number, T1 removes it first; the durable rows are those where a block must exist.
- Rule check: free lists stay out of band, nothing zeroed, `tl_forget` before dispatch kept.

**T7 — the native build inlines across files.** *native engine* · native only; size unknown until measured.
- The module is about 560 C files compiled `-O2 -fPIC … -fvisibility=hidden`, no `-flto` (`vs-aot.c:891`); the
  kernel alone is 128 files, so `tally_scope_close → tl_desc → tally_scope_toss` and every `ks_load32` are calls.
  Immutable wasm globals are loaded from memory on every use (`ModC.java` 1293–1296): `page_of` executes a hardware
  divide by a constant it reloads.
- Bound from data already in hand: the wasmtime leg folds those globals and is still within ×1.02–×1.22 of native on
  every runtime row, so folding alone is worth a few percent. Inlining is the open part.
- The measurement: the kernel as one translation unit, or `-flto`, on the same emitted C.

**T8 — a def's value read once per loop.** *emitter*
- `prog:lookup-value`: protocol-mono 14 %, protocol-bi 13 (the protocol table's var, read every call), atom-swap 9
  (`+` read by name each iteration: an identity-cache miss, then a by-string scan).
- Lever: hoist the read out of the loop — the hold moves from per iteration to per call. No cache, no ruling.
- The variant that reads without a hold (`global-read-direct`) is a use-after-free under a concurrent redefinition
  unless a def's old value is permanent: **needs a ruling**.

**T9 — the guarded row wrappers** (Perf-C's M3). *program_runtime* · not sized.
- `pg_*`: `pm_enter` (an atomic load + `pm_tick`), a try-table, `pm_leave` around each kernel call. Its inclusive
  share is the kernel work it wraps; its SELF share has not been measured and must be before it is dismissed.
- Where it clearly bites: byte-at-a-time reads, one guard per byte — `rt-known-swap-fn?` (P8), `pg_string_byte_at`.

### 4.2 Paths — one family each

Each is a ceiling of "most of the row"; what the replaced path then costs is in §6 where a gate exists.

**P1 — records.** The views are landed on main (87094f05d3): a record built and read inside one frame is never
built. A record that must EXIST — passed in, carried, stored — is unchanged: a field read 909 ns, a construction
11,729 ns (§2; probe `v2_rows.clj`). The lever that remains is PLAN's M5b, `record-struct`: one fixed-layout block,
a keyword field read as a slot read (65 % of the old record-new under `rt-kvmap-own`). Its real cost is the rest of
the record contract (assoc of a non-field key, dissoc, `=`, hash, ExtCID of an escaped record); the content-identity
question belongs with the rulings.

**P2 — protocol calls** (×365, ×127). 1.4–1.6 µs a call, of which dispatch proper — the table var's read plus the
table lookup — is 19 % / 18 %; 74–75 % is scope close + keep-set + boxing of `i`, the result and the accumulator
(T1, T2). So:
- a call-site cache (type word → method, direct call; PLAN P1 M5c) needs no ruling and is worth the 18–19 %;
- passing the long argument and result raw past a RUN-TIME type guard is what would take the rest, and PLAN §0.1 says
  protocols "call the generic entry": **needs a ruling**.

**P3 — multimethod call** (×563; 14.5 µs). Confirmed. `vfn_acc` is 71 % of the row: the dispatch fn is applied through
the generic apply path (`prog-h-hof-applyv`), `prog-h-mm-best` reads the hierarchy before the exact-key test and
returns a fresh `[true v]`, and the state atom is dereferenced twice. Lever: one deref, the dispatch fn called
directly, the exact-key hit first. A kernel port (`program_runtime.vs` `mfn_call`), so a probe pair, not the fast loop.

**P4 — keyed get** (map-get-int ×120, kw-lookup ×65). `prog--get--2` is 74 % of map-get-int: `-c2-get3` runs
`line-view?`, `prog-h-tuple?`, `type-byte`, `prog-h-ident-key?` before the probe (core.vs:3389–3405), and only a
keyword takes the direct door (5397–5405). Lever: integer keys take the direct probe (51.6 % of map-get-int for the
first two parts). On kw-lookup the whole lever is about 15 %, not the 40 % first claimed: the hash probe itself
(`hm_get` 9 %) stays.

**P5 — walking a seq** (list-walk ×685, vec-seq-walk ×255; 4.3–5.6 µs an element).
- `(first l)`: `prog--first` (core.vs:5024) is dispatch — interface-method lookup 15 %, `prog-h-ea?` 15 %,
  `vs-first` 56 % probing brand fields by string key and comparing type bytes with generic `=`; the read itself is 4 %.
- `(next s)`: `list_rest` (list.vs:235) allocates a fresh list root and SHA-seals it every step (28 % + 21 % of the
  `next`-only gate).
- `(seq v)`: builds a chunk of up to 32 cells, each a 4-slot frame with two tallied stores and a per-element string
  compare of a class name (`prog-h-lzixc`, core.vs:6378); 64–71 µs a call is 32 cells at about 2 µs. (This seat's
  earlier "(seq v) is O(n)" was wrong: it is one chunk.)
- Lever `seq-loop-cursor`: lower `seq` / `first` / `next` on a loop local to a cursor in locals. Ceiling 79 % /
  71 %; what remains (a nil test, a kind switch, the node read, a second generic body for the fallback) is unknown
  until measured. It is new work: the landed doseq cursor changes the `doseq` macro, not a hand loop.
- The list step without a seal per `next` needs the P5 ruling.

**P6 — reduce.** Landed: the vec-cursor range kernel is on main, and vec-reduce reads 16.5 ns there against 1,284
(§2). What it does not take — a reduce with any fn but `+`, or over `(map f v)` — still runs `prog--reduce--3`:
`prog-h-reduced?` is 37 % of it (the boxed constant compare of T5). `(reduce + acc (map f1 v))` over a real vector
costs 748 ns an element on main (probe).

**P7 — characters and strings** (char-scan ×842; str-concat ×22).
- `.charAt` lowers to core `nth` (analyzer.vs:17461). At index 0 it costs 778 ns: two type-byte `=` tests through
  `values-equal` are 48 % (T5). It grows 0.6–0.7 ns a character of index: `str_upos` walks from byte 0 for any string
  of 10,216 bytes or fewer (`str_uwalk`, 8 bytes a step through the load shim): 23 % of the row, 34 % at index 999.
- `(= c \a)` goes through `num-equals/2` → `eqv_m`: 20 % of the row; 201–233 ns alone.
- Lever `nth-direct-leaf`: receiver kind first, O(1) position on an ASCII string. Its own part of the 75.5 % is the
  walk plus the skipped ladder; the rest is T5's.
- str-concat: scope close 56 %, `prog--str--2` 55 %, and 14.6 % counting a string that was just built with a known
  length.

**P8 — atoms** (atom-swap ×222; 5.3 µs).
- One `(swap! a + i)`: the known-fn test `rt-known-swap-fn?` 29 % — seven byte-at-a-time compares of the fn's
  name, each through a guarded wrapper (confirmed); `+` read by name 9 %; the commit loop 53 % (applying `+` 13.5 %,
  generic equality 11 %, CAS 8 %, retire 7 %); boxes for sums past 65,535 12 %. Nothing is sealed on a swap.
- A bare `@a`: 826–915 ns, of which the kernel read is 8 %; the test chain before it 19 % (`-atom?` is
  `(= 1 …)`, T5); scope close 46 %, keep-set 21 %, the boxed add 14 %.
- Lever `swap-known-arith-entry`: a dedicated entry for a core arithmetic fn decided at compile time — about 45
  points of the row plus the 9 % lookup; CAS, pin and retire (17.5 %) stay.
- `known-swap-fn-test` alone (two compares on raw loads): the 29 %, for dynamic sites too.
- `reset!` re-finds a var by name on every call (12–17 % of the gates): confirmed, gate-only.
- A volatile is an ephemeral atom by ruling (core.vs:11636–11646). A plain-write `vswap!` contradicts it and loses
  updates under the auto-parallel runtime: **dropped**.

**P9 — building values that must exist** (alloc-map2 ×510, vec-assoc ×365, alloc-vec2 ×159, vec-conj ×39, map-assoc ×18).
- Seal at the crossing (PLAN P5): real sealing is vec-assoc 55 %, alloc-map2 28, list-walk 14, map-assoc 7.
  Confirmed, and the vector-only step uses machinery that exists (`pvassoc` under the defer flag; readers already
  seal on demand). `origin/perfc/p5-seal` is "not a landing: no pair yet". **Needs John's ruling.**
- vec-assoc without the path copy: an in-place write for a sole holder needs a ruling; the route that needs none
  is the analyzer's existing loop rewrite (`assoc` → `assoc!`) extended to an accumulator initialised from an
  argument through `(transient v)` — gate `vec-assoc-transient`.
- Map literal and `assoc` without the staging vector, the pairs blocks and a key minted and freed per call
  (`rk_kvmapown`): map-assoc 15 %, alloc-map2 13, map-get-int 11.
- vec-conj has no owner yet: `persistent!` 30 %, `values-equal` under `conj!` 15.5, `tally_store` 16, boxing 10.

**P10 — `identical?` inline** (kw-eq ×19). Confirmed: the emitter has no arm for it; `ident_raw` runs `numk` on both
operands before the pointer compare. 47 % of the row; the row then still pays its scope (34 %, T2).

### 4.3 Micro wins — small, local, mostly on the fast loop

Each is one function or one emitter arm; the share is of the row named, on the profiled tree.

| fix | where | share today |
|---|---|---|
| `identical?` as an inline handle compare | emitter (no arm exists) | kw-eq 47 % |
| `rt-known-swap-fn?`: two compares, or at least stop after the first miss of the seven | program_runtime `f_ksw` | atom-swap 29 % |
| `prog-h-ident-key?` not called for an integer key | core.vs:21849 and `-c2-get3` | map-get-int 26.5 % |
| `-atom?` / `-volatile?` answer the kernel's 0/1 directly, not `(= 1 …)` | core.vs:3523–3525 | map-get-int 12–16 %, list-walk 5, multimethod-call 4 |
| `prog-h-reduced?`: the lazy tag compared raw (its constant is over 65,535: a box per test) | core.vs:7397 | 37 % of the generic reduce path (vec-reduce before the range kernel) |
| `count` of a string: read the length from the leaf header | core's `count` on text (`char-count`, `rt-text?`); not opened line by line | str-concat 14.6 % |
| `deref`: test the atom tag first (a future is tested first today) | core.vs:1174–1200 | 19 % of a bare `@a`; 2.4 % of multimethod-call |
| `reset!`: no var found by name on every call | core.vs:11210 | 12–17 % of the `reset!` gates |
| a literal-keyword map read as one row; the keyword carries its hash | core.vs:5397–5405 | kw-lookup about 4 % (the hash) + 10 % (the tests before the probe) |
| no class-name string compare per element when a vector's seq cells are built | core.vs:6378 | vec-seq-walk 4.9 % |
| the multimethod state read once per call | program_runtime `mfn_call` | inside multimethod-call's 71 % (not separable in the profile) |

### 4.4 Dropped, unsupported, refused

| lever | why |
|---|---|
| typed call edges as a separate lever | its frames are almost entirely T1's; about 1–3 % of three rows is its own |
| a first -O1 native tier; compiler-flag micro items | no measurement supports either |
| SHA-256 through the CPU's extension | mitigates work P5 deletes; an identity-corruption risk across hosts |
| a small numeric vector as a tuple by default | no scoreboard row has that shape |
| plain-write `vswap!` | against a standing ruling, and unsafe under the auto-parallel runtime |
| hoisting a scope out of a loop | the iteration scope is what frees the iteration's temporaries |
| a per-thread value stack | refused by PLAN §0 |

## 5. The ceilings

LADDER_SECTION

## 6. Hand gates — what a replaced path costs today

GATES_SECTION

## 7. What needs John's ruling

| ruling | lever | what it decides | the numbers |
|---|---|---|---|
| seal at the crossing, not at construction (PLAN §4 item 3) | P9, P5 | whether an unpublished value has an ExtCID before something asks | vec-assoc 55 %, alloc-map2 28, list-walk 14, map-assoc 7 |
| the batched flush as the default (operator question 1) | T3 | whether a zero is freed at the toss that made it or at a later round | alloc-vec2 35 %, vec-nth 27, protocol 20 (ceilings; measurable today with `VS_TALLY_FLUSH=batched`, no build) |
| a raw long argument and result past a RUN-TIME type guard | P2 | whether a protocol call may take a typed entry its site proves only at run time (PLAN §0.1 says the generic entry) | the 74 % of the protocol rows that is not dispatch |
| a def's value read without a hold | T8 variant | whether a redefined def's old value is permanent | protocol 13–14 %; the hoist needs no ruling and takes most of it |
| in-place `assoc` for a sole holder | P9 | whether "an in-place store is a write" extends to a persistent vector the program has read | vec-assoc's scope share (36 %); the transient rewrite needs no ruling |
| native first when the build is cheap | interpreter tier | reverses BUILD-CUTOVER §5b R3's default | `INTERPRETER-TIER.md`: a cached native build is 3.4 s, the interpreter's IR 3.8 s |

## 8. Bench integrity: levers that would empty a row

The scoreboard was repaired twice on 12-02 because a row stopped doing its work on one side (BENCH-VALIDITY.md §3,
§5). Two levers here would do it again, and their gain must not be banked from the row as written:

- **The unshared atom** (`origin/perfc/unshared-atom`, extended to an explicit loop): atom-swap's atom is a
  frame-local that never escapes, so the row would become a local add against the JVM's CAS. The real-program win
  stands (Perf-C: a museum atom counter 15,976 → 12.2 ns); the row must then pass its atom in as an argument.
- **Aggregates never built in the frame**: already the case for records on main; alloc-vec2 and alloc-map2 carry
  their value to the next iteration and are still built (2,136 and 8,340 ns on main).

There is also no row that stores a built value. The only store that frees what it replaces is an atom's write: a
value replaced in an object-array slot is not freed, and a loop doing that ends "out of memory: no memory left in the
slab" (probe, `runs-2026-12-02/v2/vs-native-run1-oom.txt`). Built-and-stored through an atom costs 7.3–13.9 µs
(§2). Whether the scoreboard should carry such a row is John's call.

## 9. Unknown until measured

- What T1's mid-loop exit costs per iteration, and whether the guard keeps the rows' answers on non-long operands.
- The removable part of every *part* lever: T3 (descriptor, log, flush), T4 (call against load), T6.
- T7: the native build with the kernel as one translation unit.
- T9: the guarded wrappers' self time.
- The cursor's per-step cost (P5) and whether chars are canonical blocks (T5 for chars, P7, P10).
- Why aset-long's loop opens a scope; what `U_1503` under `lookup-value` does on the protocol rows.
- The front's compile latency (32 s for a 100-line program), outside the scoreboard.
- Every share on main after the views: the profiles are of 82d7f54737. §2 has the times on main; the shares for the
  rows the views did not touch carry over, the record rows' do not.

## 10. Receipts

- Profiles, matrix, the query tool: `bench/perfc/runs-2026-12-02/prof/` (the per-op reports and stacks at
  `bench/research@3a213986aca`).
- Baselines: `runs-2026-12-02/baseline-fixed-rows/` (82d7f54737), `baseline-main/` (main after the views).
- Probes and gates: `v1/`, `v2/`, `q6-gates/`, `h-gates/`; sources `bench/perfc/{v1_rows,v2_rows,q6_gates,h_gates,h_gates2}.clj`.
- The analysts' 53 levers with the skeptics' verdicts, verbatim: `runs-2026-12-02/levers/levers-all.json`.
