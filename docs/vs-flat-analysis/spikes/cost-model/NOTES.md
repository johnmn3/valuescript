# cost-model — where VS's read time goes, and which levers give 10x

Lane M phase 2, agent id `cost-model`. Nov 15 2026, 11:49 PM ET – Nov 16 2026 (US Eastern throughout).
A measurement and reading unit: no product source of the tree is changed. Every number is tagged **measured here**
(probe + log beside this file), *read* (file:line at the pin) or *cited*.

## Provenance

- Tree `/home/user/valuescript`, branch `lane-m/vs-flat-analysis`. Product code is main `e62199fce`:
  `git diff --stat e62199fce HEAD -- src bin scripts toolchain records` is empty (checked 12:32 AM ET). Builder
  `valuescript.wasm` sha256 `d96a5aa51e72963b…`, core `valuescript-core.wasm` `d05c7d289148e479…`.
- Tools on the PATH (printed here): wasmtime 45.0.1 (83166ba31), wabt 1.0.39. Box: 4 cores, 15 GB.
- Every timing was taken under `/home/user/lane-tools/bench.sh` (the box's one lock). Rows are the MINIMUM of three runs
  of one compiled module unless a row says otherwise; the same loop read 9.5 to 20.1 ns in four readings when another
  seat's job ran outside the lock, and the last column of each `tables/*.md` is the spread.
- Driver `bin/cm.sh <dir> <stem> <runs>`: `bin/vs compile <stem>.vs -o <stem>.wasm --debug`, `wasm-objdump -d`, then
  the module under `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864`, and twice
  more with `-C inlining=y`. `bin/table.py` makes the tables, `bin/fn.sh` cuts one function out of a disassembly.
- Harness, in every probe: one warm-up call of 2,000 iterations, `(m/lap!)`, `t0`, `(f v n)`, `t1`, `(m/lap!)` —
  `vs.memstat`'s per-class alloc / free counts over the timed call. "Allocated" is blocks allocated × class size;
  "kept" is allocated − freed inside the window. n = 200,000. A loop is `(loop [i 0 s 0] (if (< i n) (recur (inc i)
  …) s))` inside a `defn`; "nil-tested" means the operation's value is consumed by `(if (nil? X) s (inc s))`, so the
  accumulator stays a raw long and the row prices the operation and one boxed value, not a boxed sum.
- Files: `s1/` sanity · `t2/` batch 1 · `t3/` fields, u16 levers · `t4/` hints, emitter A/B · `t5/` fuel profiles ·
  `t6/` the clean rows · `t7/` defs, atoms, literals · `t8/` marginal boxes · `t9/` keeps and their profiles ·
  `t10/` the packed table · `t11/` today's block counts for the proposed tests · `t12/` Eve's byte readers ·
  `t13/` `t14/` JVM statics · `t15/` the kernel's reader rows called directly ·
  `proposed-tests/` the tests the changes would turn green · `tables/` every row.

## The answer first

1. **It is not the call.** A real call of a one-line fn with a small-int argument is inside the noise of the same loop
   without it (24.2 ns against 23.8; a second argument adds 6 ns), and the helper phase 1 timed at 1,072 ns is not
   called at all: THE INLINER copies it into the loop. The same helper costs **1,032 ns or 17.7 ns — 58× — on how
   its call site is written**.
2. **A read is slow when a number is boxed around it.** Three tiers, measured:
   - *in the rung* (raw i64 / f64 in the frame): a loop iteration 0.9 ns; an inline byte, int32-field or memory-arm
     read 11 ns, about 9 of which is a scope the iteration opens and never uses;
   - *boxed, no block made*: a leg or row call is about 5 ns; a vector `nth` 175 ns, an `aget` 95 ns, a real call 24 ns;
   - *the iteration makes or keeps one block*: **+480 to +520 ns and 128–160 B**, each further box +290 ns — a
     number box past 4,095, any double, a value read out of a `def` (477 ns), a stored element handed back by a
     compiled row (`nth` of a stored box 661 ns against 170 ns for a small int). A fresh box RETURNED across a real
     call costs 1,755 ns; an atom `deref` 2,006 ns; a keyword `get` of a 4-key map 4,585 ns and 992 B. A loop that
     hands its counter to a call runs 22.6× slower from its 4,097th iteration on.
3. **Where those 480 ns go** (fuel-sampling profile, 32 samples a loop): 56–69 % of the executed instructions are the
   close of the iteration's scope — 97 % when the iteration only keeps a stored value — 22–47 % are
   `free_block_off`, 9–22 % `alloc_block`; the read itself is 3–22 %. At least 5,300 wasm instructions an iteration for a keep alone, 8,000 for
   the helper, 42,000 for a map read.
4. **Phase 1's "int32 field 5,375 ns against float64 1,498 ns" was the field's NAME.** `id` is one of 56 property
   names the analyzer reserves; the same int32 field named `px` reads in **11.2 ns, 485× faster**.
5. **What a user can reach today**: 11–18 ns a flat-shaped read (a u16 offset slot, then the typed load), by binding
   arguments to locals in a `let` around the `recur` and by the `mmap/` memory arms; 1.3–2× on every boxed row with
   `VS_INLINING=1`; 52–93 ns for a stored element by calling the kernel's reader row directly (7×–11× under `nth` /
   `aget`). What a user cannot reach: an unboxed float64 read (no f64 memory arm, no inline float64 field),
   a boxed number taken back into the rung (no hint or cast does it; a `^long` hint makes the call 4–7× slower), a
   packed array (an `int-array` is an array of boxes).
6. **The changes that give 10× are small and in the emitter** — type the inliner's `let` (58×–220× on helper-shaped
   code), box once at a boxed sink, read float64 fields and f64 memory inline (134×–340×), let a declared field beat
   a reserved name (485×) — plus two kernel changes: a scope that never materialized closes with no keep (3.9×, and 7×–11×
   executed without the wrapper, on every reader row that hands back a stored value) and a scope that keeps without opening a log. §7 ranks them.
7. **A packed table read from ordinary VS source today** (`t10/flatscan.vs`, §8; 8,192 records): **10.4–13 ns a field
   and 21 B a record**, against 6,469 ns and 1,571 B for the same field of a map in a vector (600×, 75×) and 825 ns
   and 391 B for a struct in a vector. The two cliffs are on the same page: the same read through nested helper fns
   2,580 ns, an f64 column 3,708 ns.
8. **Eve's own byte readers, as its JVM branch spells them, are the slowest thing measured here** (`t12/`, §9; VS
   compiles the `:clj` branch): `ru8` 3,110 ns, `ru32` 21,708 ns, **`ri64` 52,468 ns and 10.6 KB allocated a read**,
   against 9.6 ns through a memory arm — 5,500×. The `^long` hints are honored as Clojure's conversions and cost
   2.5×–8× by themselves; `aget`, `(long …)`, `(int …)` and `unchecked-int` unbox nothing; a negative byte is a
   stored box. The JVM's speed idioms are VS's slow path.

## 1. Sanity — three phase-1 rows reproduced (measured here)

`s1/s1.vs`, `s1/run1.log` (Nov 15, 11:50 PM ET, `bin/vs run`):

| row | phase 1 | here | B allocated / kept per op |
|---|---:|---:|---|
| bare loop + float add | 10 ns | 9.5 ns | 0 / 0 |
| inline `(.charCodeAt s i)` + int add | 15 ns | 11.4 ns | 0 / 0 |
| u16 through the `u16-at` helper, then the byte it names | 1,072 ns | 1,078.6 ns | 192 / 0 |
| (added) bare loop + int add | — | 0.9 ns | 0 / 0 |
| (added) the helper's body written in place, a `let` for the index | — | 1,335.7 ns | 192 / 0 |

## 2. Corrections — to the brief, and to phase 1's table

| claim | what was measured | discriminator |
|---|---|---|
| "the one-line `u16-at` helper did not inline" (the brief, step 4) | It is inlined. `cm.s1/offset-slot-read` holds no `call` of `u16-at`; the helper's `rt-map?` / `host.method-call-1` / `num-mul` / `num-add` calls are in the loop | `wasm-objdump -d`, `s1/osr.txt`; the body written in place is no faster (1,336 ns) |
| "any read that goes through a call costs 1–7 µs" (the brief) | A real call is inside the noise (24.2 against 23.8 ns). What costs is a boxed number: one fresh box 508–547 ns | `t6/clean.vs`: callees defined after their callers, so they are called |
| "int32 field of one struct 5,375 ns, float64 field 1,498 ns" (REPORT.md) | The int32 field was named `id`, a reserved property name. Named `px`: 11.2 ns + sum, 25.8 ns boxed. `id`: 5,440 / 4,145 ns | `t3/fields.vs`: `F-i32-sum` against `F-id-sum`, same type, same run |
| "VS already has typed-array builders" (REPORT.md §4) as a home for columns | An `int-array` / `double-array` holds 4-byte value words: an int past 4,095 or a double keeps its own 32-byte box (31.9 B kept per `aset`) | `t6/clean.vs` aset rows; *read* `program_runtime.vs:17102-17105` |
| a multi-arity defn is a way to force a real call (this unit's first harness) | The link splits arities first; the first arity is a template and is copied: 0.7–0.9 ns, a rung loop | `t2/calls.vs` "call0 real … + boxed sum" |
| "a macro instead of a helper fn" (the brief, step 4) is a lever | The default compile refuses a user `defmacro`: `X 2 0 1489 macroexpand: the macro cm.u16/u16m is not loaded — a user macro expands only through its own fn …`, rc 75 | `t3/u16.compile.err.macro-refused` |
| `(.area r)` calls a deftype's method | `RUN-TRIP … No matching field found: area for class cm.calls.Sq`: a deftype's methods are reached through the protocol fn | `t2/batch1.log` |

## 3. The per-operation table (measured here)

ns per loop iteration (the loop's own 1 ns and, on nil-tested rows, the 23.8 ns of the box / test / scope pair
included) · bytes allocated per op · bytes kept per op · the second ns figure is with `-C inlining=y`.
Sources `t6/clean.vs` (real calls: callees defined after callers; every index a `let`-bound raw local), `t3/fields.vs`,
`t2/*.vs`, `t7/defs.vs`, `t9/keep.vs`; all rows in `tables/`.

| # | operation | form | ns | ns, inliner | B alloc | B kept |
|---:|---|---|---:|---:|---:|---:|
| — | baseline | rung loop, `let`-bound index | 1.0 | 0.9 | 0 | 0 |
| — | baseline | `(nil? j)` of a raw local: `r.so` · `box-i32` · `box-bool` · `r.sc` | 23.8 | 17.8 | 0 | 0 |
| 1 | 0-arg fn returning a constant | a template: copied, no call | 0.9 | 0.9 | 0 | 0 |
| | | a real call, nil-tested | 24.2 | 15.9 | 0 | 0 |
| 2 | 1-arg fn returning its int argument | a template: copied | 1.1 | 1.0 | 0 | 0 |
| | | a real call, small int local argument | 24.2 | 16.0 | 0 | 0 |
| | | a real call, argument past 4,095 (one fresh box) | 508 | 332 | 160 | 0 |
| | | a real call answering its argument: a STORED box past 4,095 · a vector · a keyword | 18.6 · 18.4 · 18.3 | 12.3 · 11.9 · 11.8 | 0 | 0 |
| | | a real call whose body opens a scope | 57.4 | 40.0 | 0 | 0 |
| | | `(+ x 1)` in a real callee | 68.7 | 47.2 | 0 | 0 |
| | | `(+ x 100000)` in a real callee: a fresh box RETURNED | 1,755 | 1,270 | 320 | 0 |
| 3 | a fn returning a double | the literal 1.5, copied into a boxed sink | 841 | 527 | 192 | 0 |
| | | a real call answering 1.5 | 1,954 | 1,374 | 320 | 0 |
| | | a real call `(* 1.5 x)` | 2,175 | 1,727 | 352 | 0 |
| 4 | the u16-at helper | copied, its index a computed argument (phase 1) | 1,032 | 663 | 192 | 0 |
| | | copied, its index a local | 17.7 | 13.4 | 0 | 0 |
| | | a real call, in a `let` around the recur | 2,048 | 1,412 | 320 | 0 |
| 5 | `nth` of a vector of longs | local index, elements 0..1023, nil-tested | 175 | 98.6 | 0 | 0 |
| | | local index, elements a keyword · a literal string | 179 · 175 | 101 · 99.1 | 0 | 0 |
| | | local index, elements STORED: boxes past 100,000 · doubles · built strings · one-item vectors | 661 · 662 · 669 · 675 | 484 · 487 · 473 · 483 | 128 | 0 |
| | | the kernel row called directly, `(vs.core/vector-nth2 v j)`: small ints · stored boxes · stored doubles · one-item vectors (`t15`) | 91.9 · 90.9 · 92.4 · 93.3 | 56.3 · 57.1 · 55.0 · 55.0 | 0 | 0 |
| | | computed index `(bit-and i 1023)` | 723 | 502 | 157 | 0 |
| | | local index + boxed sum | 1,422 | 1,036 | 160 | 0 |
| | | `(v j)` · `(get v j)` | 534 · 483 | 299 · 266 | 0 | 0 |
| 6 | `get` of a 4-key map by keyword | `(get m :score)`, nil-tested | 4,585 | 3,562 | 992 | 0 |
| 7 | `(:k m)` | `(:score m)` · `(m :score)` | 4,679 · 4,191 | 3,287 · 3,337 | 992 · 864 | 0 |
| | | `(:score m)` + double sum | 5,566 | 4,292 | 1,024 | 0 |
| 8 | struct float64 field | boxed, nil-tested | 581 | 354 | 160 | 0 |
| | | + double sum | 1,496 | 1,037 | 192 | 0 |
| 9 | struct int32 field | + sum (the inline rung read) | 11.2 | 7.5 | 0 | 0 |
| | | boxed, value 7 · value 100,000 | 25.8 · 617 | 17.1 · 332 | 0 · 160 | 0 |
| | | the field NAMED `id`: + sum · nil-tested | 5,440 · 4,145 | 4,091 · 2,888 | 672 · 512 | 0 |
| | | boolean field as an `if` test · ref field (holding nil; holding a vector 36.8) | 50.4 · 37.1 | 24.4 · 24.4 | 0 | 0 |
| | | `(:px r)` keyword read of the struct | 4,356 | 2,816 | 512 | 0 |
| 10 | `aget` | int-array, local index, small elements | 95.2 | 53.6 | 0 | 0 |
| | | int-array + boxed sum | 1,224 | 912 | 160 | 0 |
| | | double-array, local index | 605 | 414 | 128 | 0 |
| | | double-array + double sum | 1,612 | 1,142 | 160 | 0 |
| | | byte-array (`t12`): a byte 0..127 · a negative byte | 113 · 598 | 54.9 · 412 | 0 · 128 | 0 |
| | | the kernel row called directly, `(vs.core/rt-aget1 a j)` (`t15`): small ints · stored doubles · negative bytes | 53.7 · 52.4 · 52.8 | 24.2 · 24.5 · 26.5 | 0 | 0 |
| 11 | `aset` | int-array, small local value | 544 | 253 | 0 | 0 |
| | | int-array, value past 4,095 | 2,902 | 2,013 | 448 | **31.9** |
| | | double-array, 2.5 | 3,282 | 2,020 | 320 | **31.9** |
| 12 | `.charCodeAt` | + sum (the rung) | 11.1 | 7.3 | 0 | 0 |
| | | in a boxed sink, computed index | 617 | 423 | 157 | 0 |
| 13 | a deftype method call | `(.area r)` | — | — | — | — |
| 14 | a protocol method call | method/0 · method/1, fixed-layout deftype | 644 · 665 | 415 · 436 | 128 | 0 |
| | | method/0 on a map deftype | 728 | 460 | 128 | 0 |
| | | a method answering a float64 field + double sum | 3,252 | 2,745 | 448 | 0 |
| 15 | a closure call | `(f j)`, f a parameter, local argument | 52.9 | 24.0 | 0 | 0 |
| | | the same with a computed argument | 656 | 371 | 157 | 0 |
| 16 | a seq step over a vector | `(first xs)` + `(next xs)` (n = 20,000) | 5,072 | 4,128 | 837 | **88.7** |
| | | `(first xs)` + `(rest xs)` + `(seq xs)` | 5,040 | 4,025 | 773 | **88.7** |
| | | `(first v)` · `(count v)` alone | 1,248 · 386 | 726 · 185 | 0 | 0 |
| + | a `def` read | holding 7 · a string literal | 94.4 · 96.7 | 52.9 · 53.5 | 0 | 0 |
| | | holding 100000 · 2.5 · a vector · a map | 488 · 475 · 477 · 480 | 371 · 323 · 327 · 325 | 128 | 0 |
| + | an atom `deref` | holding a vector · holding 7 | 2,006 · 1,216 | 1,656 · 828 | 448 · 320 | 0 |
| + | a literal in a boxed sink | `:score` · `"station"` · 100000 | 17.9 · 18.0 · 36.8 | 12.1 · 12.8 · 18.4 | 0 | 0 |
| | | 2.5 · `[1 2 3]` (rebuilt each time) | 853 · 1,498 | 510 · 1,314 | 192 · 1,280 | 0 |
| + | a struct built and dropped | `(Pt. 7 2.5 true nil 100000)`, 5 fields | 6,058 | 4,275 | 1,152 | 0 |

Row 13: `(.area r)` trips at run time (§2). Row 16's 88.7 B kept a step is inside the timed window; whether a later
toss frees it was not measured.

## 4. Where the time goes

### 4.1 Three tiers, and what moves a read from one to the next

- **T0, the rung.** A loop of raw longs is 0.9 ns an iteration. An inline read adds 2 ns of loads and compares and,
  today, 8–9 ns of `r.so` / `r.sc`: a `.charCodeAt`, a field read, a memory arm and even a Double literal are not on
  the purity list (`jit_wasm.vs:9393-9411`), so the iteration opens a scope it never uses (the double-add loop is 9.2 ns
  where the int-add loop is 0.9; `t2/L-dbl.txt`).
- **T1, boxed with no block.** A leg or row call is about 5 ns (four of them, 23.8 ns). Values 0..4095, nil, booleans,
  interned strings and keywords are permanent blocks the tally skips.
- **T2, the iteration's scope materializes.** The class-5 (128 B) column of the tables counts it. It happens when
  1. *a block is allocated while the scope is innermost* — a number box past 4,095 (the box memo is consulted only
     outside every scope, `program_runtime.vs:18123-18153`), any non-integral double (two boxes: `r.bf` then
     `num-double`), a collection literal, a key mint;
  2. *a compiled callee that opened a scope hands back a block the tally counts* — `tally_scope_close` holds the
     value, tosses, and keeps it into the scope open after it, which materializes to hold it (`tally.vs:2296-2305`);
     it does so whether or not the closing scope ever allocated or kept anything. Measured (`t9/keep.vs`, Nov 16,
     12:46 AM ET): `nth` of a vector whose elements are the table's small ints, a keyword or a literal string
     170–179 ns / 0 B; the same `nth` over STORED elements — boxes past 100,000, doubles, built strings, one-item
     vectors — **661–675 ns / 128 B: +490 ns for the keep alone.** A value handed over with no scope close is not
     kept: a real call answering its argument (a pure body opens no scope) 18.4 ns whatever the argument; the inline
     ref-field read of a stored vector 36.8 ns; **the kernel row the public fn wraps, called directly, 90.9–93.3 ns /
     0 B for the very elements `nth` reads in 650–671 ns / 128 B, and 52.4 ns for the stored double `aget` reads
     in 568 ns** (`t15/direct.vs`, 1:08 AM ET) — the wrapper's close is 560 of the 650 ns.
     `aget` of a stored double 605 ns / 128 B against 95 ns for a small
     int; a fresh box returned by a real call 1,755 ns / 320 B (two scopes materialize);
  3. *a var or an atom is read* and its value is a counted block — a `def` read 477 ns / 128 B against 94 ns
     (`vars.vs:506-516`: the read keeps the value under a pin); a protocol call reads its method table from a var
     (`t2`, `cm.calls/area`: `prog:lookup-value` then `rt-ptab-call1`) and pays it on every call, 644 ns / 128 B.
- **What one box costs** (`t8/marg.vs`: a real call handed 0 to 4 `let`-bound longs past 4,095; Nov 16, 12:41 AM ET):

  | fresh boxes an iteration | 0 | 1 | 2 | 3 | 4 |
  |---|---:|---:|---:|---:|---:|
  | ns | 24.5 | 547 | 844 | 1,139 | 1,414 |
  | ns, `-C inlining=y` | 16.3 | 327 | 496 | 655 | 800 |
  | B allocated | 0 | 160 | 192 | 224 | 256 |

  The first box is **+523 ns** (its own alloc and free, and the scope: the frame, the log's 128-B chunk, the flush);
  each further box **+275 to +297 ns**. So about 290 ns is one 32-byte block made, noted and freed, and about 230 ns
  is the scope's fixed part.
- **The cliff at 4,096.** The same loop passing its own counter to a real call: 50 runs of 4,000 iterations, 24.4 ns
  an iteration; one run of 200,000, 552 ns — **22.6×**, from the 4,097th iteration on. And the SAME number
  (100,000) boxed every iteration is a fresh block every time, 563 ns: the box memo is not consulted inside a scope.
- A materialized scope is a frame pushed and a log opened — the log's first chunk is a fresh 128-byte block
  (`tally.vs:165`, `:1885-1896`) — and the recur's `r.sc` closes the log, frees the chunk, pops the frame and runs the
  flush (`:1606-1661`, `:2207-2250`).

### 4.2 Leg calls per iteration, from the disassembly

| loop | calls on the executed path of one iteration | ns | where |
|---|---|---:|---|
| the u16 helper (copied, boxed) | 15: `r.so` · `rt-map?` 2 · `box-bool` 2 · `host.method-call-1` 2 · `box-i32` 4 · `num-add/2` 2 · `num-mul/2` 1 · `r.sc` | 1,032 | `s1/osr.txt` |
| the same read typed in the rung | 2: `r.so` · `r.sc`; the three byte reads (`i32.load8_u`), the adds and the multiply inline | 17.7 | `t4/R-helper-local.txt` |
| the memory arms in place | 2: `r.so` · `r.sc`; `i32.load16_u`, `i32.load8_u` inline | 11.0 | `t4/R-mmap.txt` |
| `nth` of longs, local index | 5 in the frame (`r.so` · `box-i32` · `prog--nth--2` · `box-bool` · `r.sc`) + 8 inside `vs.core/prog--nth--2` (`r.so` · `box-i32` 2 · `values-equal` · `rt-int32?` · `box-bool` · `k7nthv` · `r.sc`) | 175 | `t6/N-nth-nil.txt`, `t2/core-nth2.txt` |
| `nth`, computed index | the same + `box-i32` of the loop counter and of 1,023, and `num-band/2` | 723 | `t2/L-nth-nil.txt` |
| struct int32 field + sum | 2: `r.so` · `r.sc`; struct test, layout compare and `i32.load` at +264 inline | 11.2 | `t3/F-i32-sum.txt` |
| struct float64 field + sum | 6: `r.so` · `box-i32` (the layout code) · `rt-field` · `num-add/2` · `r.cy` · `r.sc` | 1,496 | `t3/F-f64-sum.txt` |
| struct int32 field NAMED `id` + sum | `r.so` · `vs.core/prog-h-fieldable?` · `vs.core/prog--get--2` · `num-add/2` · `r.cy` · `r.sc`, and three compiled frames below | 5,440 | `t3/F-id-sum.txt` |
| `(:score m)` | 4 in the frame (`r.so` · `prog--get--2` · `box-bool` · `r.sc`); below it `-c2-get3`, `prog-h-ident-key?`, the key codec (`k.tk*`), `r.cp`, `r.g` | 4,679 | `t2/L-kw-nil.txt` |

Every program function is linked twice (the plain body and a keyed twin for in-RAM encryption, `boot.vs:2285-2297`);
the plain body starts with one load and one branch, which no row above can see.

### 4.3 Where the instructions go — a fuel-sampling profile

**The instrument.** wasmtime's fuel counts executed wasm instructions; a run given F units traps when they are spent
and the trap's backtrace names the stack. `bin/fuelprof.py` finds a run's total fuel T by doubling and bisection, then
runs the module at 32 fuel values spread evenly over 20 %–95 % of T and tallies which functions were on the stack.
The linked module names its program functions but not the kernel's; `bin/kmap.py` names those by matching each
unnamed body to `kernel.wasm`'s (exports by name, private functions by their place in the source file between two
exported neighbours). It attributes INSTRUCTIONS, not nanoseconds: it is blind to cache misses and to what an atomic
costs. 32 samples: a share near 50 % is ±9 points at one sigma; 6 % is two samples. One loop a program, 400,000
iterations (`t5/fs_*.vs`, `t5/batch4.named.log`, `tables/batch4-fuel-profile.md`; Nov 16, 12:23–12:29 AM ET).

Share of samples with the function anywhere on the stack (shares overlap: a box made inside `num-add` counts for both):

| on the stack | u16 helper | `nth` + boxed sum | float64 field + sum | `(:score m)` + sum | a real call with `(+ i 100000)` |
|---|---:|---:|---:|---:|---:|
| ns per iteration in that run | 1,519 | 1,636 | 1,565 | 6,069 | 1,251 |
| fuel for the whole run | 4.3 G | 6.3 G | 6.0 G | 22.4 G | 4.8 G |
| **`leg:r.sc` → `tally_scope_close` → `tally_scope_toss`** | **56 %** | **56 %** | **56 %** | 34 % | **69 %** |
| … `tally_log_close` (the scope's log closed LOST) | 53 % | 28 % | 34 % | 12 % | 62 % |
| … `tally_flush` | — | 22 % | 19 % | 6 % | — |
| `free_block_off` (wherever called) | 41 % | 22 % | 25 % | 31 % | 47 % |
| `alloc_block` (wherever called) | 16 % | 9 % | 16 % | 16 % | 22 % |
| `leg:r.cy` → `tally_keep_set` (the carried boxed accumulator) | — | 19 % | 9 % | — | — |
| `leg:runtime.box-i32` | 28 % | 12 % | — | — | 31 % |
| the arithmetic rows (`num-add/2`, `num-mul/2`) | 16 % + 16 % | 3 % | 12 % | — | 12 % |
| **the read itself** | `host.method-call-1` 6 %, `rt-map?` 6 % | `prog--nth--2` **12 %** | `rt-field` **22 %** (its box included) | `prog--get--2` 81 % | — |

Every sample from 20 % to 95 % of T sat inside the loop, so the loop is at least three quarters of T: **at least 8,000
wasm instructions an iteration for the u16 helper, 11,800 for `nth` + sum, 11,250 for the float64 field, 42,000 for the
map read**. (The rung form of the same u16 read was not profiled; it runs in 17 ns.)

- **In the three "read + sum" loops the read is 12–22 % of the work; more than half is the close of the iteration's
  scope.**
- **`free_block_off` is the single heaviest function, 22–47 % of all instructions for two or three frees.** It is deep
  rather than long: `tl_forget` → `tl_desc` → `region_in_foreign_run`; `free_block_off_dispatch` → `region_foreign_p`,
  `page_of` twice, `read_class_idx`, `free_on_owned_page` → `page_no_queue` → `bitmap_free_in_page_plain` →
  `read_bm_off` / `read_data_off` / `read_block_size`, `fl_push`; then `track_free_bump` → `page_of` again
  (`alloc.vs:3343-3356`, `:3358-3420`, `:3647-3695`). The innermost frames of the samples are those accessors — the
  `read_block_size` family 12–22 % of self samples, `tl_desc`, `tl_page_of_desc`, `page_of`, `tl_col`.
  `tally.vs:255-262` records the same reading of Oct 28 ("the cost was the calls, not the arithmetic; wasmtime inlines
  nothing by default"), and the inliner column of §3 is its size here: 1.3–2× on every boxed row.
- **A boxed accumulator costs a `tally_keep_set` and a flush every iteration** (19 % + 22 % of the `nth` loop).
- **The map read is the one row where the read itself dominates** (81 %): two probes (`r.cp` 22 %, `r.g` 12 %), each
  minting, hashing (`xxh3_128` 12 %) and freeing its key, inside three nested compiled frames of `vs.core`. Only a
  TEXT key takes the one-probe row (`core.vs:4185`, `rt-hm-get3`); a keyword takes `prog-h-ident-key?`, then
  `contains?`, then `get`.
- The harness's own allocation tracking is two of 32 samples in the boxes-only loop (`track_alloc_bump`, `track_set`);
  phase 1's untracked reading of the helper row (1,072 ns) and this harness's (1,067–1,079 ns) agree.

**Three one-cause loops** (`t9/fs_*.vs`, `t9/batch8.named.log`, `tables/batch8-keeps.md`; Nov 16, 12:47–12:49 AM ET;
same instrument, 32 samples, 400,000 iterations, every value nil-tested so no sum is carried):

| on the stack | keep only: `aget` of a stored double | one fresh box: a real call handed a long past 4,095 | a protocol call (method/0) |
|---|---:|---:|---:|
| ns per iteration in that run · B allocated | 728 · 128 | 538 · 160 | 685 · 128 |
| fuel for the whole run | 2.9 G | 2.6 G | 2.8 G |
| `leg:r.sc` (every scope close) | **97 %** | 66 % | 47 % |
| … `tally_scope_keep` — the callee's close keeping its value into the caller | 34 % | — | 34 % (most of it inside `prog:lookup-value`, 41 %) |
| … … of which `tl_keep_skip` (is the block permanent?) · `tally_hold` · `tl_scope_mat` (frame + log opened) | 19 % · 12.5 % · 9 % | — · — · 12.5 % | 16 % · 12.5 % · 12.5 % |
| … `tally_scope_toss` — the loop's own close | 44 % | 66 % | 38 % |
| … … `tally_log_close` · `tally_drop` (the kept value let go) | 28 % · 12.5 % | 59 % · — | 22 % · 9 % |
| `free_block_off` · `alloc_block` | 25 % · 6 % | 41 % · 25 % | 19 % · 9 % |
| `leg:runtime.box-i32` | — | 34 % | — |
| the read or the call itself | `rt-aget1` one sample (3 %) | — | `rt-ptab-call1` 19 % |

- **A keep-only iteration is its two scope closes**: 31 of 32 samples, at least 5,300 instructions an iteration
  (three quarters of 2.85 G over 400,000). The callee's close (hold, keep into the caller,
  materialize the caller) is about half, the caller's toss (close the log, free its 128-B chunk, let the value go)
  the other half. The log's own open and close are 12 of the 32 samples (`tl_scope_mat` 3, `tally_log_close` 9).
- **A protocol call is a var read first**: `prog:lookup-value` (the method table, read from its var and kept) is 41 %
  of the instructions, the dispatch and the call 19 %, the loop's toss 38 %.

## 5. Source-level levers, each measured

**The flat-shaped read** — a u16 offset slot of a 64,000-byte string, then the byte it names (`t3/u16.vs`; every
variant answers 20,200,000). Default backend, minimum of three runs, and with wasmtime's inliner (`t3/batch2b.log`,
Nov 16, 12:35–12:37 AM ET); the byte emitter (`VS_UNI_FRAME=bytes`, minimum of three, `t4/batch3.log`).

| variant | ns | ns, inliner | ns, byte emitter | B alloc |
|---|---:|---:|---:|---:|
| the helper fn, called with a computed index (phase 1's row) | 1,032 | 663 | 1,067 | 192 |
| **the same helper, its index argument a local** | **17.7** | 13.4 | 17.4 | 0 |
| the same shape with a value under 4,096 (row calls, no fresh box) | 177 | 106 | 189 | 0 |
| the helper's value `let`-bound inside it (computed raw, boxed once) | 505 | 346 | 510 | 160 |
| a multi-arity helper (copied all the same: no `call` in `R-real`) | 1,022 | 665 | 1,056 | 192 |
| the helper with `^long` / `^String` hints | **7,766** | 5,492 | 7,548 | 1,055 |
| the helper with `unchecked-add` / `unchecked-multiply` / `unchecked-inc` | 1,031 | 645 | 1,047 | 192 |
| written out as a macro would expand it (index expression twice, no `let`) | 17.2 | 13.6 | 17.6 | 0 |
| by hand, `let`s around the `recur` | 17.7 | 13.4 | 17.6 | 0 |
| the helper called in a `let` around the `recur` | 17.6 | 13.4 | 17.6 | 0 |
| a REAL call of the helper (defined after its caller; `t6/clean.vs`) | 2,048 | 1,412 | — | 320 |
| `mmap/u16` then `mmap/u8` at the string's payload address, in place | **11.0** | 7.4 | 10.9 | 0 |
| the memory arms behind two helper fns, nested | 2,394 | 1,734 | 2,475 | 320 |
| the memory arms behind the helper fns, `let` around the `recur` | 10.9 | 7.4 | 11.2 | 0 |
| `mmap/i32` + sum · `mmap/i64` + sum | 10.5 · 10.9 | 6.8 · 6.7 | 10.7 · 10.3 | 0 |
| `mmap/f64` + double sum | 2,709 | 1,917 | 2,759 | 335 |
| the memory arms with the address a `let`-bound (boxed) local of the frame | 1,314 | 1,072 | 1,431 | 255 |

**Hints, casts, unchecked math, `definline`, `^:pure`** (`t4/hints.vs`; every row carries the computed index's box as
well as the sum's, so read them against each other):

| `(recur (inc i) (+ s (nth v (bit-and i 1023))))` and its variants | ns | ns, inliner | B alloc |
|---|---:|---:|---:|
| plain | 1,632 | 1,282 | 191 |
| `(long (nth …))` · `^long (nth …)` · `(int (nth …))` | 1,618 · 1,589 · 1,761 | 1,302 · 1,261 · 1,510 | 191 |
| `(let [x (long (nth …))] …)` · `(let [^long x (nth …)] …)` around the recur | 1,601 · 1,560 | 1,224 · 1,149 | 191 |
| `unchecked-add` · the add in a `definline` · loop locals `(long 0)` | 1,724 · 1,583 · 1,590 | 1,302 · 1,284 · 1,208 | 191 |
| the add in `(defn add-h ^long [^long s ^long x] (+ s x))` | **6,975** | 5,699 | 1,023 |
| the sum kept under 1,024, so only the index's box is fresh | 874 | 623 | 157 |
| doubles: plain · `(double (nth …))` | 2,009 · 2,075 | 1,454 · 1,645 | 191 |
| a real call of a `^:pure` fn · of the same fn unmarked | 23.5 · 23.7 | 16.1 · 15.7 | 0 |

**Flags.**

| lever | measured |
|---|---|
| wasmtime's inliner, `-C inlining=y` (`VS_INLINING=1`; off for `vs run` and `vs test`, `scripts/vs-wasm-leg:332-352`) | 1.3–2× on every boxed row (§3's second column), nothing on the rung rows |
| `VS_UNI_FRAME=bytes` (the byte emitter against the default DSL backend) | the same bytes allocated on every row, times inside the noise: not a lever |
| `VS_UNI_FRAME=why` | one gap in the whole program, the `ns` form (`UNI-GAP w5-emit-typed: type 1313755936`): no defn fell off the typed frame — the slow rows are typed frames compiling boxed code |
| `--aot` (`wasmtime compile` once, `--allow-precompiled`) | the whole process, three runs each of a 1.45 MB module: 1.30 / 1.32 / 1.40 s plain, 1.24 / 1.36 / 1.36 s precompiled (`t8/batch7.log`). The loops run the same machine code: not a lever for a read |
| a user `defmacro` | refused by the default compile, rc 75 (§2). Under `VS_CLI_HOST=embed VS_CLI_COMPILE=session` (the launcher's session compile, `scripts/vs-wasm-leg:2205-2235`) the 12-line probe `t3m/u16m.vs` ran 3 min 43 s and ended rc 1: `X 4 0 0 0`, `vs-embed: image trapped: wasm trap: wasm unreachable instruction executed` (`t3m/ses.err.tail`; one attempt, fresh scratch, not root-caused). So a macro is not a lever reachable from the CLI at this pin; its expansion written by hand is the "macro" row above |

What the levers say:

- **Shape is worth 58×–220× today.** The same helper is 1,032 or 17.7 ns, the same memory-arm helpers 2,394 or
  10.9 ns, on whether the call site's argument is a local. A computed argument makes THE INLINER wrap the copy in a `let`, the
  rung does not type that `let` (§6), and the copy compiles boxed.
- **No hint, cast or unchecked op brings a boxed number into the rung**: every variant allocates the same 191 B.
- **A `^long` hint costs 4–7×.** The analyzer lowers a parameter hint to `(loop [s (long s) x (long x)] body)` and a
  return hint to `(unchecked-long (loop [s s x x] …))` (`analyzer.vs:1737-1785`): two loops with carried boxed locals and
  three conversion rows a call — `t4/H-param.txt`: `num-long/1` ×2, `num-add/2`, `num-ulong/1`, `r.cy` ×5, `r.so` ×4 —
  seven materialized scopes an iteration.
- **An inlined helper beats a real one by 116×** when its value is a number past 4,095 (17.6 against 2,048 ns): the
  inliner is doing the work a raw calling convention would otherwise have to.
- `^:pure` changes nothing (the emitter's purity is its own proof); `definline` is a `defn`.

## 6. THE INLINER's rules, and the rung's (read)

**THE INLINER** (`src/vs/kernel/wasm/program_runtime.vs:15499-15966`) is a pre-pass of the compile in the program
runtime (`clobox` → `il_root` → `il_walk` → `il_call`), not a wasm-level inliner.

- *A template* is a top-level `(defn f [p…] body)`: at most 8 params, each a plain local (no destructuring, no `&`,
  `:15911-15926`); not `^:dynamic` / `^:redef` (`:15909`); at most 256 IR nodes in a program's own namespace, 64 in a
  `vs.` namespace (`:15930-15931`); every node a literal, local, name, var ref, quote, call, `if`, `do`, `let`, vector /
  set / map literal, `loop`, `throw`, a `recur` inside its own loop, or — a program's own namespace only — an interop
  form (`il_size`, `:15626-15678`). Never `fn`, `letfn`, `try`, `set!`, `def`, `new`, the fn's own name, a free local.
- *Multi-arity is split first* (`boot.vs:537-540`, `masplit-all`), and the first def of a name keeps the template key
  (`:15952-15958`): the FIRST arity is copied at its argument count, the others are called.
- *Where a call is replaced*: in a `def` root, outside any nested `fn`; only a template stored by an EARLIER form of
  the same compile (`il_late`, `:15576-15582` — a callee defined after its caller is called); at the template's
  arity; at most 64 sites a root; never inside a copy just made; never in a REPL session (`:15945-15950`).
- *The copy*: the body with its locals renumbered; a parameter whose argument is a literal or a local is replaced by
  it outright (`il_pure`, `:15687-15689`); every other parameter is bound by a wrapping `let` (`:15795-15813`).
- *Never copied*: a protocol method (a table dispatch), a fn value or closure, a variadic fn, a recursive fn.

**The rung** (`src/vs/jit_wasm.vs:3294-3515`, `:4370-4391`, `:4998-5031`) is where a number is a raw i64 / f64.

- A frame is a rung frame when its body calls a `vs.core/num-*` op and holds no `set!` of a local
  (`w5-body-rung-frame?`, `:3650-3652`).
- A value is raw only at a rung SINK: a `let` / `loop` binding's init, a recur feed, an operand of a rung op, an `if`
  test (`w5-emit-as`, `:4370-4373`). The producers: an i32 literal, a rung local, a guarded parameter, the `num-*`
  arithmetic / bit / compare ops over rung operands, `(.charCodeAt s i)`, the integer memory arms (`mmap/load-i32 i32
  u8 u16 i64 load-i64`), an int32 struct field read, an `if` of two rung arms, an ELIDED `let`, a loop whose every exit
  is rung (`w5-rung-mt`, `:3465-3482`).
- Every other position is a BOXED sink — a call's argument, a fn's result, a collection item, a `let` body in value
  position, a predicate's operand. There `w5-emit-as-boxed` (`:4374-4391`; the backend's `d-emit-as-boxed`,
  `wasm/backend.vs:533-544`) calls `w5-emit-typed`, which never answers a rung type: a rung-typed expression is
  compiled as the row call over BOXED operands — each operand boxed first, the answer a new box. Measured:
  `(identity (+ i 100000))` makes three boxes an iteration, where one would do.
- A `let` is a rung value only when it is ELIDED — every init and the body on the purity list (`w5-rung-let-mt`,
  `:3510-3511`; `w5-sc-pure?`, `:9395-9411`: literals, locals, `if` / `do`, rung `num-*` calls, lets and loops of those).
  A `.charCodeAt`, a memory arm, a field read or a Double literal in it and the `let` is boxed.
- A parameter is raw only through THE PARAMETER EDGE (`:3320-3361`, `:3654-3806`, `:5263-5274`): tested once at entry
  (a Long in i32; or a string leaf, for a `.charCodeAt` target), the frame carrying a rung body and a boxed body. Not
  for a frame with a fn-level `recur`; never a Double. One failing parameter and the whole call runs the boxed body.
- A fn's result is always a box: both bodies are emitted at the host type (`w5-emit-guarded`, `:5269`, `:5272`).
- Nothing takes a BOXED number into the rung: `long` (op 32) and `unchecked-int` (33) are typed only over an operand
  that is already a rung long (`:3444`); `double` has no arm.
- A box of 0..4095 is the constant table's; past it `leg:runtime.box-i32` reads a memo that is filled only outside
  every scope, so inside a fn body or a loop iteration it is a fresh block (`program_runtime.vs:18123-18153`). A
  non-integral Double is boxed twice — `r.bf` then `vs.core/num-double` (`jit_wasm.vs:4405-4412`; measured: class 3
  400,006 blocks for 200,000 evaluations of the literal 1.5).

## 7. The ranked change list

Ranked by what each buys a flat field read per unit of cost and risk. "Expected" is always a MEASURED stand-in row —
the same work written the way the change would compile it — never a measurement of the change: nothing here was
built. Every emitter change has two homes, the byte arms in `src/vs/jit_wasm.vs` and their twins in
`src/vs/wasm/backend.vs`, held equal by `toolchain/dsl-backend-parity`; both are corpus files, so each is a landing
(`docs/procedure.md` §3). The brief's five are marked (a)–(e).

| # | change | where | removes (measured) | expected (measured stand-in) | proof | reach |
|---:|---|---|---|---|---|---|
| 1 | **Type the inliner's `let` in the rung** — a `let` whose body is rung-typed under its bindings is a rung value, elided or not. (c) | `jit_wasm.vs:3510-3511` `w5-rung-let-mt`; `:5022-5031` `w5-emit-rung-let`; `wasm/backend.vs:1273-1284` `d-rung-let`. `w5-sc-elide?` (`:9415-9426`) stays the scope's proof | the boxed compile of a copied helper whose argument is computed: 15 row calls, 2 boxes, a materialized scope | the same helper with a local argument: 1,032 → 17.7 ns, 192 → 0 B (**58×**); memory-arm helpers 2,394 → 10.9 ns (**220×**) | `test/vs/inline_test.vs`, `rung_charcode_test.vs`: `(.charCodeAt s (u16-at s (* 2 (bit-and i 1023))))` over 10,000 iterations allocates 0 class-3 and 0 class-5 blocks and equals the written-out form | corpus → landing. Risk low–medium: in a frame with scopes a `let` takes no hold and opens no scope (`:9221-9226`, `:9431-9435`), so its temporaries ride the iteration's scope as today |
| 2 | **Box once at a boxed sink** — a rung-typed call / `if` / `let` in a boxed position is computed raw, then boxed. (a) | `jit_wasm.vs:4374-4391` `w5-emit-as-boxed` with `w5-emit-box-local` `:4405-4427`; `wasm/backend.vs:533-544`, `:781-797`; then `w5-emit-guarded` `:5269` answers a rung body's result the same way and `w5-guard-scan` `:3688-3745` may count the result as consumed (EM1's remainder 4; EM1 changed the scan without the emit and reverted — *cited*, EM1 report §3.2) | operand boxes and row calls for every computed argument, result and collection item; and the cliff at 4,096 where it is the expression's OPERAND that is past it | computed index 723 ns / 157 B → the local-index row's 175 / 0; closure call 656 → 52.9; `(identity (+ i 100000))` three boxes → one | a loop past 4,096 iterations: `(kid (bit-and i 1023))` allocates 0 blocks an iteration; `(kid (+ i 100000))` exactly 1 class-3 block (today 3) | corpus → landing. Risk medium: one more scratch local of each raw type a frame |
| 3 | **A declared struct field beats a reserved property name** | `analyzer.vs:2952` (the `(not (host-get-served? k))` conjunct), `:2919-2928`. The miss arm stays today's lowering for a non-struct target | three compiled frames and three materialized scopes a read | 5,440 → 11.2 ns, 672 → 0 B (**485×**) | `test/vs/struct_deftype_readers_test.vs`: `(deftype R [^:int32 id ^:float64 value])`, `(.-id r)` in a loop: 0 blocks | corpus → landing. TODAY: do not name a field any of the 56 names |
| 4 | **float64 and boolean struct fields inline; a float64 field a Double producer; a flat-field arm beside them.** (d) | `jit_wasm.vs:4817-4818` `w5-field-code-ok?`; `:4841-4850`; `:3451`, `:3565` (the field arm of `w5-rung-call-mt`); `:4906-4968`; `wasm/backend.vs:1092-1197`; for the flat arm the analyzer's field table, `analyzer.vs:2653-2691`, `:2952-2960` | the `rt-field` row, its `mk_dbl` box, and in a sum the boxed accumulate | float64 field + sum 1,496 ns / 192 B → the int32 field's 11.2 / 0 (**134×**); boolean 50.4 → about 12. A flat read as an offset-slot load then a typed load: the memory-arm chain is 11.0 ns today | `test/vs/fixed_layout_struct_test.vs`: a float64 field summed over 10,000 structs allocates 0 blocks | corpus → landing |
| 5 | **f64 / f32 memory arms in the rung** | `jit_wasm.vs:3381-3384`, `:3448`, `:4680-4689`, `:4788-4806`; `wasm/backend.vs:1017-1091`. The rows exist: `program_runtime.vs:21480-21490` | a row call over a boxed address and a boxed Double answer | `mmap/f64` + sum 2,709 ns / 335 B → `mmap/i64`'s 10.9 / 0 (**250×**) | `test/vs/mmap_arms_test.vs`: the f64 sum loop allocates 0 blocks | corpus → landing |
| 6 | **`long` / `double` take a boxed operand into the rung; hints lower to them without a `loop`.** (a) | `jit_wasm.vs:3444` (op 32), `:4573-4577`, `w5-emit-lng-of` `:4766-4787` as the inline unbox, a `double` op in `w5-rung-opname` `:3377-3403`; `analyzer.vs:1737-1747`, `:1769-1785` | the boxed accumulator and its carry (`r.cy` 19 % + flush 22 % of the `nth` loop's instructions) | `nth` + boxed sum 1,422 ns / 160 B → the read's own 175 / 0 (**8×**); the hinted helper 6,975 → its unhinted cost | `(+ s (long (nth v j)))`: 0 blocks an iteration; `(long 2.7)` 2, `(long nil)` and `(long "x")` throw what the row throws today | corpus → landing |
| 7 | **A scope that never materialized closes with no keep.** (b) | `tally.vs:2296-2305` `tally_scope_close`: when the closing scope was never materialized (`ThreadUnsafe_TALLY_SDEPTH` below its depth — the test `:1870-1872` and the toss `:2213` already make) it allocated nothing and kept nothing, so its value was alive before it opened: toss and answer it. The emitter-side twin: the purity list (`jit_wasm.vs:9393-9411`) learns the kernel rows that cannot allocate, so core's reader rows (`core.vs:6177-6201` `prog--nth--2`, `:9480-9484` `prog--aget--2`) open no scope at all | the hold, the keep into the caller, the caller's materialization (frame, 128-B log chunk), its toss, and the drop: 31 of 32 samples of a keep-only iteration (§4.3) | `nth` of a stored box / double / string / vector 661–675 ns / 128 B → the same row over permanent elements, 170–179 / 0 (**3.9×**); `aget` of a stored double 605 → 95; a struct out of a vector, then its int32 field, 825 → about 190. Executed without the wrapper (`t15`): the row called directly reads those stored values in 91–93 ns (`nth`, **7×**) and 52 ns (`aget`, **10.8×**), 0 B | `proposed-tests`, `change-7`: `nth` of a stored box past 4,095, nil-tested: 0 class-5 blocks an iteration (today 1); `test/vs/scope_per_form_test.vs`, `supersede_carry_scope_test.vs` unchanged | kernel (`tally.vs`) → kernel rebuild + landing. **Soundness is argued here, not proven**: today's precedents are a kernel row called directly (its answer is not kept by the calling frame — `t15`, and it is how every compiled core fn uses the rows), the inline ref-field read (a stored vector handed over with no keep, 36.8 ns) and the scope-less callee (18.4 ns); the case to rule out is a value reachable only through an argument its caller then lets go — today this keep covers it. For the memory model's owner before it is built |
| 7a | **A scope that keeps without opening a log; the log's first chunk staged per thread.** (b) | `tally.vs:1885-1896` (`tl_scope_mat` opens the log with the frame), `:1539-1559`, `:2054-2058`, `:463-472`, `:165`, the stage at `:497-522`, `:1606-1661`, `:2207-2250` | for a keep-only scope the 128-B chunk's alloc and free; for a scope with boxes one of its alloc / free pairs | by instruction count the log's open and close are 12 of 32 samples of a keep-only iteration (§4.3): about **1.6×** on the rows change 7 does not reach — a def read (477 ns against 94), a protocol call (644 against 57). In nanoseconds unknown until built | `proposed-tests`, `change-7a`: a loop reading a def'd vector, 0 class-5 blocks (today 1) | kernel (`tally.vs`) → the same kernel build as 7. Rule 12: the stage is the per-thread scratch worklist chunks already use (U5.9 4′); a WON log's chunks are spliced into the enclosing log (`:1621-1632`), so only a LOST close may hand its chunk back — to be checked against the four conditions before it is built |
| 8 | **The purity list learns what cannot allocate** — a Double / Long literal, an integer memory arm over a rung address. (b) | `jit_wasm.vs:9393-9411` (`w5-sc-numeric-call?`, `w5-sc-pure?`); ops 30 / 31 and 40–45 | an unused `r.so` / `r.sc` pair an iteration | double-add loop 9.2 → the int loop's 0.9 ns; a memory-arm scan 11.0 → about 2 (**5×** on a scan's floor) | `test/vs/scope_per_form_test.vs`: no `leg:r.so` in the loop's disassembly; time within 3× the reference loop | corpus → landing. Not `.charCodeAt` or a field read: their slow paths call rows that may allocate |
| 9 | **wasmtime's inliner on for `vs run` / `vs test`, or the kernel's accessors inlined at its build** | `scripts/vs-wasm-leg:339-352`; `alloc.vs` `read_*`, `page_of`; `tally.vs` `tl_col`, `tl_word*` | call overhead inside `free_block_off`, `tl_desc` | 1.3–2× on every boxed row (measured, §3) | the tables' second column | a flag today (`VS_INLINING=1`). *Cited* cost, the launcher's table: +2.1 s and 801 MB of Cranelift compile at a 0.79 MB module, +12.6 s and 4.76 GB at 5.71 MB |
| 10 | **The protocol call dispatched at its site, its table not read from a var** (EM1's remainder 1) | `macros.vs:2170` `expand-defprotocol-leg`; `program_runtime.vs:85689-85695`; `:24014-24018` | a var read that materializes the scope, a table lookup, an apply | 644 ns / 128 B → a real call of the same body, 49–57 ns / 0 B | `test-xfail/eve-migration/calls/protocol_call_test.vs` (its 2× bar) | emitter + link (a form module addressing the link's table) |
| 11 | **Raw parameters and results across real calls.** (a) | `jit/runtime_abi.vs:825-834` (every entry is `(i32^k) → i32`); `jit_wasm.vs:5263-5274`; THE LINK's direct-call resolution, `boot.vs:4471`, `:4872`; `docs/abi.md` (the `member` row's signature, invariants I6 / I7) | a fresh box per numeric argument past 4,095 (508 ns) and per numeric result (1,755 ns: two scopes) | the u16 helper as a real call 2,048 ns / 320 B → 17.6 / 0 copied | the `C-ku16` row of `t6/clean.vs`: 0 blocks | emitter + records + link + the ABI document: the largest change here. After 1, 2 and 6 it matters only where THE INLINER cannot copy — recursive fns, callees defined later or in a later window, fns past 256 nodes |
| 12 | **Packed primitive columns.** (e) | `core.vs:9672-9674`, `:9480-9484`; `program_runtime.vs:17102-17105` | the boxes: 36 B an element past 4,095, 605 ns to read a stored double | today's `aget` inline would save the row only (95 → about 12 ns for small ints). A packed kind — element kind + byte payload, `aget` a bounds test and a typed load — is the memory arms' 10.5 ns | a 10,000-element double column keeps 80,000 B, not 360,000; a sum allocates 0 blocks | core + emitter; needs 5 for doubles |
| 13 | **Smaller rows**: a keyword key on the one-probe map row; a Double literal a program constant; core's `(= (type-byte c) 18)` typed raw; the number table widened below zero (−128..4095), so a signed byte or a −1 is never a block | `core.vs:4185`; `jit_wasm.vs:4405-4412`; `core.vs:6180`; `program_runtime.vs:18125` (the unsigned `>= 4096` test of `cbox_i32`), `:18152-18153` | a second probe and key mint; two boxes a literal; `box-i32` ×2 + `values-equal`; a stored box and its keep for every negative small number | map `get` 4,585 ns (its probes are 34 % of its instructions); the literal 2.5 853 ns against a keyword literal's 17.9; `nth` 175 ns, 13 calls; `aget` of a negative byte 598 ns / 128 B against 113 / 0 for a byte 0..127 | `bench/memcost/opcost.vs` rows; `t12/everead2.vs` `G-aget` | corpus → landing; the number table is the kernel's (`program_runtime.vs`) → the kernel build |

**(c) "inlining small fns" already exists** and is the largest single effect measured here: the same helper is 17.6 ns
copied and 2,048 ns called. Its gaps are change 1 (the `let` it wraps a computed argument in), callees defined after
their callers or in a later compile window, protocol methods, and fn values.

**(b) "no scope for a callee proven non-allocating"** is three different costs. The unmaterialized pair is 8–9 ns an
iteration (change 8); a real call whose body opens a scope is 57.4 ns against 24.2 for one whose body does not (the
pair, and that body's own test). The third is the large one and was not in the brief: **a callee's scope that
allocated nothing still keeps its value into its caller at the close, and that keep is +490 ns** whenever the value
is a stored block (change 7). The purity proof exists (`w5-sc-pure?`); what it lacks is the list of things that
cannot allocate — and the kernel's close lacks the one test that the closing scope never materialized.

**Order of work.** 1 → 2 → 3 are three small corpus edits that can ride ONE landing with 4, 5, 6 and 8 (rule 22: one
change list, one build): together they take the helper-shaped flat read from 1,032 ns to the 11–18 ns the hand-written
form measures, and remove the float64 and reserved-name cliffs. 7 and 7a are the kernel's, one separate build, and 7
is the one that moves every ordinary `nth` / `get` / `aget` of a stored value. 11 last.

**The proving tests are written and run RED** — `proposed-tests/flat_read_levers_test.vs`, eight deftests, one a
change (1–7 and 7a). Each asserts the loop's ANSWER first, then the BLOCKS the loop
allocates an iteration, read from `vs.memstat`'s per-class laps (class 3 the 32-B number box, class 5 the 128-B log
chunk), so the verdict is a count and load on the box cannot move it. Run through `bin/vs test` at this pin
(`t11/batch10.log`, Nov 16, 12:55 AM ET): `FAIL flat_read_levers_test.vs (8 passed, 9 failed)` — the eight answers
hold, the nine block-count assertions fail, as designed. The test verb prints a verdict only, so the same loops as a
plain program print today's counts (`t11/counts.vs`, `t11/batch12.log`, 1:02 AM ET; 10,000 iterations; the log's
labels "change 7" and "change 7b" are this list's 7a and 7):

| change | loop | number boxes an iteration (class 3) | log chunks an iteration (class 5) | the test asserts |
|---:|---|---:|---:|---|
| 1 | the u16 helper called with a computed index | 2.0 | 1.0 | 0 · 0 |
| 2 | a real call, its argument computed to a small number | 2.5 | 1.0 | 0 · 0 |
| 2 | a real call, its argument computed past 4,095 | 2.5 | 1.0 | 1 · 1 |
| 3 | an int32 field named `id` + sum | 2.9 | 3.9 | 0 · 0 |
| 4 | a float64 field + double sum | 2.0 | 1.0 | 0 · 0 |
| 5 | `mmap/f64` + double sum | 6.0 | 1.0 | 0 · 0 |
| 6 | `(+ s (long (nth v j)))` | 0.9 | 0.9 | 0 · 0 |
| 7 | `nth` of a stored box past 4,095, nil-tested | 0 | 1.0 | 0 · 0 |
| 7a | a def read of a vector, nil-tested | 0 | 1.0 | — · 0 |

## 8. A packed table scanned from ordinary VS source (a measurement instrument)

`t10/flatscan.vs`, `t10/batch9.log`, `tables/batch9-flatscan.md` (Nov 16, 12:53–12:55 AM ET; minimum of three runs).
**Not Eve's container**: no type key, no digest, no strings, no checked gate, and the window is not a value. It is
the smallest thing that has a flat read's shape — a root of column offsets, then typed loads — written the way
today's compiler types it, beside the same 8,192 records `{:id i :name "station" :score (* 1.5 i) :active true}` as
a vector of maps and as a vector of fixed-layout structs `(deftype Rec [^:int32 ident ^:float64 score ^:boolean
active])`. The table lives in a `(mmap/reserve! 262144)` window: `[n][off-id][off-score][off-score2][off-active]`,
then an i32 column, an f64 column, an i64 column (the score in halves) and a u8 column.

| held as | bytes kept per record | built by allocating |
|---|---:|---:|
| a vector of 4-key maps | **1,571** | 175.7 MB for 8,192 records |
| a vector of structs (int32, float64, boolean) | **391** | 12.0 MB |
| the packed table | **21** (by construction) | 172,052 B |

| one field read per iteration (index a `let`-bound local) | ns | ns, inliner | B alloc |
|---|---:|---:|---:|
| packed: i32 column, its offset read once before the loop | **10.8** | 7.4 | 0 |
| packed: i32 field through the root's offset slot on every read | **11.2** | 8.0 | 0 |
| packed: the same through two helper fns, `let` around the `recur` | 12.0 | 8.0 | 0 |
| packed: the same through the helper fns, nested in the argument | **2,580** | 1,748 | 311 |
| packed: i64 column | 10.8 | 7.7 | 0 |
| packed: f64 column | **3,708** | 2,607 | 461 |
| packed: u8 column as an `if` test | 10.4 | 7.0 | 0 |
| packed: two fields of one row (i32 + i64) | 13.0 | 9.5 | 0 |
| maps: `(:id (nth v r))` + sum | 6,469 | 4,844 | 1,038 |
| maps: `(:score (nth v r))` + double sum | 6,738 | 5,635 | 1,168 |
| structs: int32 field of `(nth v r)` + sum | 825 | 622 | 144 |
| structs: float64 field of `(nth v r)` + double sum | 2,168 | 1,594 | 208 |
| structs: boolean field of `(nth v r)` as a test | 874 | 642 | 144 |

- **A flat-shaped read is 10–13 ns from VS source today** — offset slot and typed load, both in the rung — 600× under
  the map's and 76× under the struct's, at 75× and 19× less memory. Reading two fields of a row costs 2 ns more.
- **Both cliffs of this unit sit one line away.** Nest the helpers in an argument and the same read is 2,580 ns
  (change 1: 215×). Make the column f64 and it is 3,708 ns (change 5: 343×).
- **The struct rows are the keep, not the field**: the int32 field alone is 11.2 ns (§3), `nth` over small ints
  170 ns; 825 ns is the stored struct handed back by `nth`'s close (change 7).

## 9. Eve's own flat byte readers, compiled by VS — the JVM idioms priced

A sister lane reported on Nov 16 that Eve's flat code carried JVM-only shapes which had to be respelled for jank.
This section asks the same of VS from the cost side. **VS compiles the JVM branch**: the compiler's read of a source
selects a reader conditional's `:clj` branch, else `:default` (`src/vs/reader.vs:1602-1617`; the only other dialect
is `cljs`), and Eve's flat code has no branch of VS's own (*read*, `/home/user/eve-0932/src/eve/flat/*.cljc` at
`67fbb79bf`, 16 files, 10,733 lines: 245 `#?(:clj`, 59 `:jank`, 79 `:default`, 0 `:vs`).

**The readers** — `chunk.cljc:63-67`, copied verbatim into `t12/everead.vs`; the same bodies with hints and casts
taken off, the `:cljs` branch's spelling (`chunk.cljc:94-98`) and the memory arms over the same bytes in
`t12/everead2.vs` (`t12/batch11.log`, Nov 16, 12:58 AM–1:01 AM ET; minimum of three runs; every spelling answers
the same sums; the index a `let`-bound local, the best case for every row):

```clojure
(defn- ru8 ^long [^bytes b ^long i] (bit-and (long (aget b (int i))) 0xFF))
(defn- ru16 ^long [^bytes b ^long i] (bit-or (ru8 b i) (bit-shift-left (ru8 b (inc i)) 8)))
(defn- ru32 ^long [^bytes b ^long i] (bit-or (ru16 b i) (bit-shift-left (ru16 b (+ i 2)) 16)))
(defn- ri32 ^long [^bytes b ^long i] (long (unchecked-int (ru32 b i))))
(defn- ri64 ^long [^bytes b ^long i] (bit-or (ru32 b i) (bit-shift-left (ru32 b (+ i 4)) 32)))
```

| one read + sum, ns / B allocated | the JVM branch, verbatim | hints and casts off | the `:cljs` spelling | a memory arm |
|---|---:|---:|---:|---:|
| `ru8`, bytes 0..127 | 3,110 / 697 | 1,229 / 160 | 1,227 / 160 | **9.8 / 0** |
| `ru8`, bytes −128..−1 | 3,883 / 858 | 1,432 / 160 | — | — |
| `ru16` | 8,978 / 2,030 | 1,919 / 216 | 1,862 / 216 | **9.7 / 0** |
| `ru32` | 21,708 / 4,836 | 3,438 / 336 | 3,389 / 368 | **9.7 / 0** |
| `ri32` | 26,059 / 5,700 | — | — | (the i32 arm) |
| `ri64` | **52,468 / 10,640** | 6,573 / 636 | — | **9.6 / 0** |
| scopes materialized a read (class-5 blocks), JVM branch | `ru8` 5.0 · `ru16` 14.8 · `ru32` 35.3 · `ri32` 41.3 · `ri64` 77.5 | 1.0 | 1.0 | 0 |

`(aget b j)` of a byte array alone, nil-tested: 113 ns / 0 B for a byte 0..127, **598 ns / 128 B for a negative
byte** — a byte array holds value words, and a negative number is a stored box that the row's close keeps (§4.1).

- **An i64 read spelled the JVM's way costs 52 µs and 10.6 KB in VS; the same eight bytes through a memory arm cost
  9.6 ns and nothing: 5,500×.** Even `ru8` is 317×.
- **The hints are the largest single factor, 2.5×–8×.** VS honors `^long` / `^double` as Clojure's conversions, on
  parameters and on the return (`analyzer.vs:1715-1785`): each hinted fn body runs inside two `loop`s with a checked
  `long` per hinted parameter and an `unchecked-long` of the value, five materialized scopes a call. `^bytes`,
  `^ints` and `^String` are read and ignored. On the JVM these hints remove boxing; in VS they add it.
- **`(long …)`, `(int …)`, `unchecked-int` and `bit-and … 0xFF` unbox nothing** (§5): with the hints off the readers
  still cost 1.2–6.6 µs. The nesting `ru32` → `ru16` → `ru8` IS copied by THE INLINER (one materialized scope a
  read, not one a helper), but `aget` is a row call that answers a box, so every shift, mask and `bit-or` after it
  is a row call over boxes: 2.75 number boxes a `ru16`, 6.5 a `ru32`, 15.9 a `ri64` (class-3 counts, `t12/batch11.log`).
- **What the JVM idioms cost elsewhere in this unit**: a primitive array is an array of boxes (`aset` of a number
  past 4,095 keeps 31.9 B, §3); a protocol method call 644 ns against 49–57 for the same body called directly; a
  helper with a `try` in it is never copied (§6). Counts of those shapes in Eve's flat code (*read*, grep over the 16
  files): `^long` 231 · `^bytes` 174 · `aget` 405 · `aset` 255 · `alength` 117 · `unchecked-` 157 · `(long ` 327 ·
  `(int ` 293 · `System/arraycopy` 22 · `deftype` 108 · `defprotocol` 19 · `satisfies?` 55 · `instance?` 73 ·
  `(catch ` 31; 471 top-level defns.
- **`rf64` did not compile.** The JVM branch's `:default` arm is `(Double/longBitsToDouble (ri64 b i))`
  (`chunk.cljc:68`). Naming a `Double/` static makes THE JAVA PRELUDE put `src/java/lang/Double.vs` in front of the
  program (`scripts/vs-wasm-leg --java-libs t12/everead_f64.vs`: `interop.vs`, `Character.vs`, `Number.vs`,
  `Double.vs`), and that file defines its `NaN` through a `defmacro` (`Double.vs:23-24`, `(defmacro def-nan …)
  (def-nan)`), which `vs compile` refuses: `X 2 0 1601 macroexpand: the macro java.lang.Double/def-nan is not
  loaded — a user macro expands only through its own fn …`, rc 75. Seen twice on fresh scratch, two different
  programs (`t12/everead_f64.vs`, `t13/jvmstat.vs`; tree `60c1d229c`, product code main `e62199fce`, wasmtime
  45.0.1). RECONCILE (`t14/batch14.log`, 1:04 AM ET): the suite's own test of the same static,
  `test/vs/pkt_a6a_numbers_test.vs`, run alone through `bin/vs test -v`, is **WALLED with the same line**
  (`VS-TEST: files=1 pass=0 fail=0 walled=1`), and `bin/vs run` of the probe exits 75 with it. The refusal is the
  compiler's stated rule — "a host that loaded nothing — the stock wasmtime CLI's batch compile — refuses the call"
  (`analyzer.vs:9470-9488`) — meeting two prelude files that still use a macro (`Double.vs:23-24`, `Float.vs:19-20`).
  So at this pin **no program that names a `Double/` or `Float/` static compiles on the default path**, Eve's `rf64`
  included. Not fixed here (not this seat's files); reported with its provenance.
- **`System/arraycopy` is not served.** A program calling it compiles with a warning (`unresolved callee
  java.lang.System/arraycopy`) and the run trips at the call, uncaught by a `(catch Throwable …)` around it:
  `RUN-TRIP form 103 java.lang.System/arraycopy`, rc 1 (`t13/jvmstat2.vs`, `t13/batch15.log`, 1:05 AM ET, fresh
  scratch). Eve's flat code at `67fbb79bf` — which already holds the jank lane's fix `aeea95040` — still calls it at
  22 sites in the branch VS compiles (*read*: `build.cljc` 3, `column.cljc` 3, `container.cljc` 1, `image.cljc` 3,
  `place.cljc` 1, `sio.cljc` 2, `stream.cljc` 9).
- **The rest of the readers' vocabulary is served, with the JVM's meanings** (`t13/jvmstat3.vs`, `t13/batch16.log`,
  1:08 AM ET): a byte array's `aget` is signed (−1), `(bit-and (long (aget b 0)) 0xFF)` is 255, `(unchecked-int
  4294967295)` is −1, `(bit-shift-left 1 40)` is 1,099,511,627,776, `alength` and `aclone` answer. So the JVM branch
  of the integer readers is CORRECT under VS — every spelling above answers the same sums — and only slow.
- **What this says for the port**: Eve's flat reader will not reach 100–200 ns a field in VS as its JVM branch is
  written, at any landing short of changes 1, 2, 6 and 12 together; its five byte readers respelled over the memory
  arms (or `.charCodeAt` of a string parameter) reach 10 ns today. VS has no reader feature of its own to hang that
  spelling on (`reader.vs:1614-1617`), so the respelling needs either a `:vs` feature in the reader or a seam
  namespace VS supplies — a decision for the eve-flat seat and the coordinator, not made here.

## 10. What a user can reach today, with no landing

Each row is measured in this unit (§3, §5).

| do | instead of | measured |
|---|---|---|
| bind a computed argument to a local in a `let` AROUND the `recur`, then pass the local | passing the expression | 17.7 against 1,032 ns for the u16 helper; 175 against 723 ns for `nth` |
| read packed bytes with `(.charCodeAt s i)` — `s` a PARAMETER of the fn (the string test is made once, at entry) — or the memory arms at `(+ (vs.core/rt-addr s) 24)`, the address handed in as a parameter and carried as a loop local | a `let`-bound address (a boxed local); helper fns nested in an argument | 11.0 ns (u8, u16, i32, i64) against 1,314 and 2,394 ns |
| give a struct int32 fields with names that are not reserved and that no second type shares | `id` `name` `type` `value` `val` `keys` `k` `v` `length` `ns` `meta` `doc` `args` `body` `class` `fn` `form` `init` `items` `method` `op` `params` `rest` `slot` `target` `test` … (`analyzer.vs:2919-2928`); a float64 field in a hot sum | 11.2 ns against 5,440 (reserved), 1,126 (shared name), 1,496 (float64) |
| define a helper before its caller, single-arity, under 256 nodes, no `fn` / `try` in it | a helper defined later, a protocol method, a closure | 17.6 ns copied against 2,048 called, 644 through a protocol |
| leave `^long` / `^double` hints off | hinting to "help" | 6,975 against 1,632 ns; Eve's `ru32` 21,708 against 3,438 |
| spell a byte reader as a memory arm over an address parameter (or `.charCodeAt` of a string parameter) | `(bit-and (long (aget b (int i))) 0xFF)` over a byte array, composed through `ru8` → `ru16` → `ru32` | 9.6–9.8 ns against 3,110–52,468 (hinted) and 1,229–6,573 (unhinted) |
| accumulate raw values (int32 fields, byte reads, arithmetic on them) | summing boxed reads | `nth` + sum 1,422 against 175 ns for the read |
| where the element is a stored value (a number past 4,095, a double, a string, a collection) and the types are known, call the kernel row: `(vs.core/vector-nth2 v j)`, `(vs.core/rt-aget1 a j)` — internal names that skip the public fn's type dispatch and argument checks | `(nth v j)`, `(aget a j)` | 91–93 against 650–671 ns; 52 against 561–568 ns; 0 against 128 B |
| read a def, an atom or a protocol table once, outside the loop, and pass it in | reading it per iteration | a parameter 18 ns; a def of a collection 477; an atom `deref` 2,006 |
| keep collection literals out of loops | `[1 2 3]` per iteration | 1,498 ns and 1,280 B each |
| `VS_INLINING=1` for anything that runs longer than its Cranelift compile | the default for `vs run` / `vs test` | 1.3–2× on every boxed row |

A flat-shaped read — offset slot, then typed load — therefore already runs at **11–18 ns** in ordinary VS code today,
for u8 / u16 / i32 / i64 payloads, when it is written this way: 60–100× under phase 1's 1,072 ns and well under the
100–200 ns target. What cannot be reached from source today: an f64 payload read unboxed (2,709 ns), a point read
that hands a Double or a number past 4,095 to boxed code for less than about 500 ns, and the natural nested-helper
shape Eve's own `.cljc` uses.

## 11. Not done, and open

- **Nothing was built.** Every "expected" in §7 is a measured stand-in row. No kernel rebuild, link or landing was
  run in this round, by the round's rules.
- **Changes 7 and 7a were not built.** 7's "expected" is a measured row of the same read over permanent elements,
  and its soundness is an argument (§7), not a proof. 7a's is an instruction share (12 of 32 samples, ±9 points at
  one sigma), not nanoseconds.
- **One thread only.** Every row ran on the main thread of a single-thread program. `bench/1brc/bench_dump.vs:67-69`
  records that on a worker (adopted pages) each hold allocates and frees an entry (*cited*, not re-run).
- **The fuel profile counts instructions**, 32 samples a loop; it does not see cache misses or the price of an atomic.
- **Eve's `.cljc` reader as a whole was not compiled or timed here** (the eve-flat seat's). Its five byte readers
  were, verbatim (§9); a field read through its `deftype`s, protocols and seam functions sits on top of them and was
  not measured.
- **Tagged immediate numbers** (a number past 4,095 that is no block at all) were not investigated: every word past
  the memory's end already reads as a "handle" (`program_runtime.vs:9303-9304`), and whether that range is free was
  not established.
- **The seq step's 88.7 B kept a step** was measured inside the timed window only; whether a later toss frees it was
  not followed.
- **Timings are minimum-of-three on a shared box** whose other seats ran jobs outside the lock; the orders of
  magnitude and the bytes are the finding, the third digit is not. Bytes allocated are exact and repeat run to run.
- A deftype's construction (6,058 ns, 14 number boxes for 5 fields) and the map literal's (*cited*, `bench/memcost/
  opcost.vs`) are writes; this unit priced reads.
- **The two refused JVM statics were reported, not root-caused or fixed**: `Double/` / `Float/` (the prelude's own
  macro meets the batch compile's refusal of every user macro) and `System/arraycopy` (unresolved). With the session
  compile's trap on a user `defmacro` (§5, one attempt) they are one family: at this pin a user macro has no working
  path from the CLI. Whether the wider suite walls on them was not measured — only `pkt_a6a_numbers_test.vs` was run.
- **The packed table of §8 is not a value.** It lives in a reserved window with no owner the tally knows: how a flat
  value is held, shared and freed under the memory model is the lane's design question, and this unit did not touch
  it. The 10–13 ns is the read's price once the bytes are addressable, nothing more.
- **`.charCodeAt` on a string as a byte carrier** reads UTF-16 code units; a byte payload above 0x7F carried in a
  string was not tested here (phase 1's and this unit's strings are ASCII).
