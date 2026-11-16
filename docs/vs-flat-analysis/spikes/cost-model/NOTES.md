# cost-model — where VS's read time goes, and which levers give 10x

Lane M phase 2, agent id `cost-model`. Created Nov 15 2026, 11:49 PM ET; updated as measurements land.
**Status: IN PROGRESS** — sections marked *(pending)* have no measurement yet.

## Provenance

- Tree: `/home/user/valuescript`, branch `lane-m/vs-flat-analysis`, HEAD `77ebaa7a8` (main `e62199fce` plus this lane's
  docs). No source file of the tree is changed by this agent.
- Tools on the PATH (printed here): wasmtime 45.0.1 (83166ba31), wabt 1.0.39 (`wasm-objdump`, `wasm2wat`).
- Box: 4 cores, 15 GB. Every timing below was taken through `/home/user/lane-tools/bench.sh` (one global lock).
- Scratch: `/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model/`; probe sources and
  trimmed logs are copied beside this file.
- Driver: `cm.sh <dir> <stem> <runs>` — `bin/vs compile <stem>.vs -o <stem>.wasm --debug` (names attached),
  `wasm-objdump -d`, then the module run `<runs>` times under
  `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/`.
- Harness (in every probe): `(m/lap!)`, `t0`, `(f v n)`, `t1`, `(m/lap!)` — `vs.memstat`'s per-class alloc / free counts
  over the timed call; "allocated" = blocks allocated × class size, "kept" = allocated − freed inside the window.
  n = 200,000 unless a row says otherwise. One warm-up call of 2,000 iterations first.

## 1. Sanity — three phase-1 rows reproduced (measured here)

`s1/s1.vs`, `s1/run1.log` (Nov 15, 11:50 PM ET, `bin/vs run`), `s1/run2.log` (two more runs of the compiled module):

| row | phase 1 | here, run 1 | bytes allocated / kept per op |
|---|---:|---:|---|
| bare loop + float add | 10 ns | 9.5 ns | 0 / 0 |
| bare loop + int add | — | 0.9 ns | 0 / 0 |
| inline `(.charCodeAt s i)` + int add | 15 ns | 11.4 ns | 0 / 0 |
| u16 through the `u16-at` helper, then the byte it names | 1,072 ns | 1,078.6 ns | 192 / 0 |
| the same, the helper's body written in place (a `let` for the index) | — | 1,335.7 ns | 192 / 0 |

Run-to-run spread on this box, same module: the bare float loop read 9.5, 9.7, 17.7 and 20.1 ns in four readings; a
process outside the bench lock (another seat's `scripts/check-js`) was running during the slow ones. Rows below are
the minimum of three runs.

## 2. First findings, from the disassembly of the sanity probe

**CORRECTION to the brief: the one-line helper IS inlined.** `wasm-objdump -d s1.wasm`, function
`cm.s1/offset-slot-read`: it holds no `call` of `cm.s1/u16-at`; the helper's body is in the loop (its
`rt-map?` / `host.method-call-1` / `num-mul` / `num-add` calls). THE INLINER (`src/vs/kernel/wasm/program_runtime.vs:15499-15966`,
read) copies any earlier single-arity `defn` of ≤ 8 plain params and ≤ 256 body nodes (64 in `vs.` namespaces) made of
literal / local / name / call / if / do / let / loop / collection literals / interop. So "the call" is not what the
1,072 ns measured, and writing the body in place by hand is no faster (1,336 ns).

**What the 1 µs is made of** (read from the same disassembly; timings of the parts are in §3–§4):

- The copy is compiled on the BOXED path. The inliner binds the non-trivial argument in a `let`
  (`(let [i' (* 2 (bit-and i 1023))] body)`), and that `let` sits in value position (the index of the outer
  `.charCodeAt`). The unboxed rung types a `let` only when the let is *elided* — every init and the body proven
  non-allocating (`jit_wasm.vs:3510-3511` `w5-rung-let-mt` → `w5-sc-elide?`, `:9415`), and the purity test knows
  nothing of `.charCodeAt` (`w5-sc-pure?`, `:9395-9411`: literals, locals, if / do, `num-*` rung ops, lets / loops of
  those). So the whole body falls to `w5-emit-typed`: each `+` and `*` is a call of the checked tower row
  (`prog:vs.core/num-add/2`, `num-mul/2`) over boxed operands, and each `.charCodeAt` is the analyzer's full method
  dispatch — `prog:vs.core/rt-map?`, `leg:runtime.box-bool`, then `leg:host.method-call-1` by name.
- Counted on the executed path of one iteration of the rung copy of `offset-slot-read` (`s1/osr.txt`, lines 101-778):
  15 calls — `r.so` 1 · `rt-map?` 2 · `box-bool` 2 · `host.method-call-1` 2 · `box-i32` 4 (operands under 4,096: the
  table answers) · `num-add/2` 2 · `num-mul/2` 1 · `r.sc` 1. The outer `.charCodeAt` and the two loop adds are inline.
- A number at or past 4,096 boxed inside a scope is a FRESH 32-byte block every time: `leg:runtime.box-i32`
  (`program_runtime.vs:18123-18153`) answers 0..4095 from a constant table, and past it reads a 65,536-entry memo that
  is filled only outside every scope ("A box made inside a scope is that scope's: its toss frees it, so the memo
  leaves it alone"). The probe's u16 values are 25,185.
- That first logged allocation MATERIALIZES the iteration's scope (`tally.vs:1855-1896`, THE LAZY SCOPE), and the
  recur's `r.sc` then tosses it: the log is closed and the blocks freed. 192 B allocated and 192 B freed per iteration.

**The same function exists twice.** Every program function is linked as a pair (`func[9146]` and `func[9147]`
`cm.s1/u16-at`): the first begins `i32.const 480 · i32.load · if · call <the second> · return`, and the second is the same
body with every `i32.load` replaced by `call leg:runtime.ks-load32`. One load and one branch per call on the fast copy.

## 3. Batch 1 — first per-operation readings (measured here, Nov 16 2026, 12:08–12:12 AM ET)

Sources `t2/calls.vs`, `t2/reads.vs`, `t2/misc.vs`; log `t2/batch1.log`; the whole table `tables/batch1.md`. Minimum of
three plain runs; the second ns column is the minimum of two runs with wasmtime's own inliner on (`-C inlining=y`).
The "blocks" column is allocations / frees by size class over the 200,000 iterations (class 3 = 32 B, the number
box; class 4 = 64 B; class 5 = 128 B; class 7 = 576 B).

**These rows are superseded where §4 (the clean batch) re-measures them**: this batch taught two things about the
harness itself, both of which are findings.

1. *A multi-arity `defn` does not stop THE INLINER.* The link splits it by arity first, and the first arity keeps the
   template key, so `(defn c0 ([] 7) ([x] x))` was copied into its callers: "call0 real … + boxed sum" ran at 0.7–0.9 ns,
   a rung loop. A callee is really CALLED only when it names itself, holds a `fn` / `try` / `set!` / `new`, is variadic,
   `^:redef` / `^:dynamic`, larger than 256 nodes, or is defined after its caller.
2. *A computed argument is compiled over boxed operands.* `(nth v (bit-and i 1023))` in a rung frame emits
   `box-i32(i) · box-i32(1023) · num-band/2 · prog--nth--2` (`t2/L-nth-nil.txt`): the loop counter is boxed to compute
   a number the rung already had. Past 4,096 that box is a fresh block. So the "nil-tested" read rows below each carry
   one fresh box that is the ARGUMENT's, not the read's (class 3: 195,907 of 200,000 iterations — every `i` ≥ 4,096).

| operation | ns/op | ns/op, `-C inlining=y` | B allocated/op | B kept/op | blocks (alloc/freed) |
|---|---:|---:|---:|---:|---|
| loop: int add (rung) | 0.9 | 0.9 | 0 | 0 | — |
| loop: double add (rung) | 9.2 | 5.9 | 0 | 0 | — |
| call of a template (inlined) + sum | 0.9 | 0.9 | 0 | 0 | — |
| inlined literal 7, boxed and `nil?`-tested (`r.so` · `box-i32` · `box-bool` · `r.sc`) | 23.4 | 15.7 | 0 | 0 | — |
| real call, callee opens a scope, nil-tested | 62.8 | 40.0 | 0 | 0 | — |
| inlined `(+ x 1)` in a boxed sink (one `num-add/2` row call), small | 47.2 | 30.9 | 0 | 0 | — |
| **one fresh box**: identity of an int past 4,096, nil-tested | **508** | 345 | 160 | 0 | c3 200,003 · c5 200,016 |
| two fresh boxes: `(+ x 100000)` in a boxed sink | 800 | 513 | 192 | 0 | c3 400,003 · c5 200,016 |
| the double literal 1.5 in a boxed sink (`r.bf` then `num-double`: two boxes) | 841 | 527 | 192 | 0 | c3 400,006 · c5 200,016 |
| `(* 1.5 x)` in a boxed sink (three boxes) | 1,502 | 748 | 224 | 0 | c3 600,003 · c5 200,016 |
| `(* 1.5 x)` + boxed double sum (four boxes) | 2,270 | 1,473 | 256 | 0 | c3 800,003 · c5 200,016 |
| closure `(fn [x] x)` through a param, arg `(bit-and i 1023)` | 656 | 371 | 157 | 0 | c3 195,907 · c5 195,920 |
| protocol method/0, fixed-layout deftype, nil-tested | 644 | 404 | 128 | 0 | c3 3 · **c5 200,016** |
| protocol method/1, fixed-layout deftype, nil-tested | 684 | 441 | 128 | 0 | c3 3 · c5 200,016 |
| protocol method/0 + boxed sum | 1,601 | 1,128 | 160 | 0 | c3 199,183 · c5 200,016 |
| protocol method/0, map deftype, nil-tested | 728 | 460 | 128 | 0 | c5 200,016 |
| `(.area r)` on a deftype instance | — | — | — | — | RUN-TRIP: "No matching field found: area" — a deftype's methods are reached through the protocol fn only |
| `(get m :score)`, 4-key map, nil-tested | 4,585 | 3,562 | 992 | 0 | c3 1,000,003 · c4 600,004 · c5 1,000,016 |
| `(:score m)` | 4,679 | 3,287 | 992 | 0 | the same |
| `(m :score)` | 4,191 | 3,337 | 864 | 0 | c3 1,000,003 · c4 600,004 · c5 800,016 |
| `(:score m)` + double sum | 5,566 | 4,292 | 1,024 | 0 | |
| struct float64 field (two layouts share its name: `rt-field2` row), nil-tested | 617 | 759 | 160 | 0 | c3 200,003 · c5 200,016 |
| the same + double sum | 1,586 | 1,065 | 192 | 0 | c3 400,003 · c5 200,016 |
| struct int32 field NAMED `id`, nil-tested | 4,099 | 2,952 | 512 | 0 | c3 400,003 · c4 200,004 · c5 600,016 |
| the same + sum (phase 1's 5,375 ns row) | 5,338 | 3,821 | 672 | 0 | |
| struct boolean field as an `if` test (two layouts) | 70.3 | 33.0 | 0 | 0 | — |
| unhinted deftype field (a ref: the stored box), nil-tested | 67.9 | 42.3 | 0 | 0 | — |
| the same + double sum | 1,205 | 888 | 160 | 0 | c3 200,003 · c5 200,016 |
| `(.-score (nth v i))` struct in a vector + double sum (phase 1: 2,064) | 2,210 | 1,712 | 223 | 0 | c3 595,907 · c5 200,016 |
| `(:score (nth v i))` map in a vector + double sum (phase 1: 7,030) | 6,760 | 5,422 | 1,183 | 0 | c3 1,395,907 · c4 600,004 · c5 1,200,016 |
| `.charCodeAt` + sum (rung) | 11.1 | 7.3 | 0 | 0 | — |
| `.charCodeAt` in a boxed sink (nil-tested) | 617 | 423 | 157 | 0 | c3 195,907 · c5 195,920 |
| `.-length` of a 64,000-byte string + boxed sum | 1,591 | 1,312 | 192 | 0 | c3 400,002 · c5 200,016 |
| `count` of that string + boxed sum | 2,368 | 1,783 | 320 | 0 | c3 400,002 · c5 400,016 |
| `alength` + boxed sum | 1,344 | 1,026 | 160 | 0 | |
| `first` of a vector, nil-tested | 2,079 | 1,337 | 192 | 0 | c3 400,003 · c5 200,016 |
| `count` of a vector + boxed sum | 2,694 | 2,039 | 320 | 0 | c3 400,002 · c5 400,016 |
| seq step `(first xs)` + `(next xs)`, nil-tested (n = 20,000) | 5,037 | 4,071 | 837 | **88.7** | c3 38,282 · c4 31,878/14,394 · c5 88,418 · c7 3,754/2,726 |
| `[i]` built and dropped | 1,445 | 999 | 1,311 | 0 | c3 195,907 · c5 200,016 · c7 400,004 |
| `(identity (+ i 100000))` | 1,020 | 678 | 223 | 0 | c3 595,907 (three boxes where one would do) · c5 200,016 |
| `aset` int-array, value past 4,096 | 3,532 | 2,778 | 543 | **31.9** | c3 991,810/791,813 · c5 600,013 |
| `aset` double-array, 2.5 | 3,247 | 2,597 | 351 | **31.9** | c3 595,906/395,909 · c5 400,013 |

What this batch establishes:

- **Three cost tiers.** (T0) typed in the rung: 1–11 ns. (T1) boxed, no block made: a leg or row call is about 5 ns —
  `r.so` + `box-i32` + `box-bool` + `r.sc` is 23 ns, a real call with its own scope 63 ns, a `rt-field2` row 45–50 ns
  over that baseline. (T2) the iteration makes ONE block: +480 ns, and about +270 ns for each block after the first.
- **The 128-byte class-5 block is the scope's log.** Every iteration that allocates anything, or keeps a block that is
  not permanent, materializes its scope (`tally.vs:1885-1896`): a frame pushed, and the log's first chunk allocated
  (`TALLY_CHUNK_FIRST_CLASS` 5, `tally.vs:165`); the recur's `r.sc` tosses it — every noted block looked up, flag-tested
  and freed, the chunk freed, the zero queue flushed (`tally.vs:1606-1661`, `:2207-2250`). The class-5 column is the
  count of materialized scopes: 1 per iteration for one box, **5 per `get` of a 4-key map**, 3 per read of a struct field
  named `id`, 1 per protocol call that allocates nothing at all.
- **An `int-array` / `double-array` is an array of boxes.** A stored int past 4,095 or any non-small double keeps a
  32-byte box (31.9 B kept per `aset`), beside its 4-byte slot (`program_runtime.vs:17102-17105`, `acc_slot`: an i32
  load of a value word). There is no packed primitive array in the language today.
- **wasmtime's inliner is worth 1.3–2× on every boxed row** and nothing on the rung rows. `vs run` and `vs test` leave
  it off (`scripts/vs-wasm-leg:332-352`); `VS_INLINING=1` turns it on.

## 4. Batch 2 — struct fields (measured here, Nov 16 2026, 12:18–12:21 AM ET)

Source `t3/fields.vs`, log `t3/batch2.log`, table `tables/batch2-fields.md`. One type per field name, no reserved
name, unless the row says otherwise.

| operation | ns/op | ns/op, `-C inlining=y` | B allocated/op | B kept/op |
|---|---:|---:|---:|---:|
| int32 field + sum (the inline rung read) | **11.2** | 7.5 | 0 | 0 |
| int32 field, boxed and nil-tested (value 7: the table's box) | 25.8 | 17.1 | 0 | 0 |
| int32 field holding 100,000 + sum | 11.4 | 8.0 | 0 | 0 |
| int32 field holding 100,000, boxed and nil-tested (a fresh box) | 617 | 332 | 160 | 0 |
| float64 field, boxed and nil-tested | 581 | 354 | 160 | 0 |
| float64 field + double sum | 1,496 | 1,037 | 192 | 0 |
| boolean field as an `if` test | 50.4 | 24.4 | 0 | 0 |
| ref field, nil-tested | 37.1 | 24.4 | 0 | 0 |
| `(:px r)` keyword read of a struct | 4,356 | 2,816 | 512 | 0 |
| **int32 field NAMED `id`** + sum (phase 1's row) | **5,440** | 4,091 | 672 | 0 |
| int32 field NAMED `id`, nil-tested | 4,145 | 2,888 | 512 | 0 |
| float64 field named `score` + double sum (phase 1's row) | 1,475 | 1,021 | 192 | 0 |
| int32 field whose name a second type shares (that one unhinted) + sum | 1,126 | 813 | 160 | 0 |
| int32 field through a helper fn `(defn px-of [r] (.-px r))` + sum | 11.0 | 7.4 | 0 | 0 |
| float64 field through a helper fn + double sum | 1,492 | 1,032 | 192 | 0 |
| protocol method answering an int32 field, nil-tested | 630 | 449 | 128 | 0 |
| protocol method answering an int32 field + sum | 1,486 | 1,172 | 160 | 0 |
| protocol method answering a float64 field + double sum | 3,252 | 2,745 | 448 | 0 |
| int32 field of `(nth v (bit-and i 1023))` + sum | 1,019 | 686 | 159 | 0 |
| the same through the helper fn | 1,856 | 1,493 | 191 | 0 |
| float64 field of `(nth v …)` + double sum | 2,319 | 1,746 | 223 | 0 |
| `(Pt. 7 2.5 true nil 100000)` built and dropped (5 fields) | 6,058 | 4,275 | 1,152 | 0 |

**CORRECTION to phase 1's table ("int32 field of one struct 5,375 ns, float64 field 1,498 ns").** The 5,375 ns is not
the int32 read: it is the field's NAME. `id` is one of 56 property names the analyzer reserves for its own AST nodes
(`src/vs/analyzer.vs:2919-2928` `host-get-served?`: `id name type value val vals keys k v length ns meta doc args body
class fn form forms init items method op params rest slot target test then else expr fields template …`, and every
name led by `_`), and `prop-get-node` tests that list BEFORE the struct field table (`:2952`). A reserved name compiles
to `(if (prog-h-fieldable? r) (get r :id) (host property "id"))` — `t3/F-id-sum.txt`: `vs.core/prog-h-fieldable?`,
`vs.core/prog--get--2`, a boxed `num-add/2` — three materialized scopes and 672 B a read. The same int32 field named
`px` is 11.2 ns and 0 B: **485× faster**. The discriminator: `F-i32-sum` against `F-id-sum`, same type, same
program, same run.

What the inline int32 read is (`t3/F-i32-sum.txt`): the struct test (in the slab, word 0 zero, tag 26 at +256), the
layout word at +8 compared with the layout keyword's leaf, then `i32.load` at +264 — four loads, four compares, no
call. Its 11 ns is mostly the iteration's `r.so` / `r.sc` pair: a field read is not on the purity list, so the loop
opens a scope it never uses.

The float64 field is not inlined (`jit_wasm.vs:4817-4818` `w5-field-code-ok?`: int32 and ref only). Its loop is six
calls an iteration (`r.so`, `box-i32` of the layout code, the `rt-field` row, `num-add/2`, `r.cy`, `r.sc`) and two
fresh boxes: the row's `mk_dbl` and the sum's.

## 5. Batch 3 — source-level levers on the flat-shaped read (measured here, Nov 16 2026, 12:20–12:23 AM ET)

Source `t3/u16.vs` (a u16 offset slot of a 64,000-byte string, then the byte it names — every variant answers
20,200,000), compiled twice: `VS_UNI_FRAME=bytes` (three runs, the minimum) and the default DSL backend (one run).
Log `t4/batch3.log`, table `tables/batch3-hints-u16ab.md`. Three plain runs of the default backend with the inliner
column are §6's batch 2b.

| variant | ns/op, byte emitter | ns/op, DSL backend | B allocated/op |
|---|---:|---:|---:|
| the helper fn `u16-at`, called with a computed index (phase 1's row) | 1,067 | 1,196 | 192 |
| **the same helper fn, its index argument a local** | **17.4** | 19.7 | 0 |
| the same shape with a value under 4,096 (row calls, no fresh box) | 189 | 188 | 0 |
| the helper's value let-bound inside it (computed raw, boxed once) | 510 | 523 | 160 |
| a multi-arity helper (inlined all the same) | 1,056 | 1,054 | 192 |
| the helper with `^long` / `^String` hints | **7,548** | 7,799 | 1,055 |
| the helper with `unchecked-add` / `unchecked-multiply` / `unchecked-inc` | 1,047 | 1,110 | 192 |
| written out as a macro would expand it (the index expression twice, no `let`) | 17.6 | 19.2 | 0 |
| by hand, `let`s around the `recur` | 17.6 | 18.6 | 0 |
| the helper fn called in a `let` around the `recur` | 17.6 | 17.7 | 0 |
| `mmap/u16` then `mmap/u8` at the string's payload address, in place | **10.9** | 12.7 | 0 |
| the memory arms behind two helper fns, nested | 2,475 | 2,543 | 320 |
| the memory arms behind the helper fns, `let` around the `recur` | 11.2 | 11.0 | 0 |
| `mmap/i32` + sum | 10.7 | 11.9 | 0 |
| `mmap/i64` + sum | 10.3 | 10.5 | 0 |
| `mmap/f64` + double sum | 2,759 | 3,172 | 335 |
| `mmap/u16` / `mmap/u8` with the address a `let`-bound (boxed) local of the frame | 1,431 | 1,349 | 255 |

- **The same one-line helper costs 1,067 ns or 17 ns — 61× — on how its call site is written.** A computed argument
  makes THE INLINER wrap the copy in a `let`; the rung does not type that `let`; the copy compiles boxed (§2). Bind the
  argument to a local first — in a `let` around the `recur` — and the inliner substitutes the local, there is no
  wrapping `let`, and the whole read is inline. This is a lever a user can pull today.
- **The memory arms are the floor: 11 ns, of which about 9 is the iteration's unused scope** (`r.so` / `r.sc`: a
  memory arm is not on the purity list, `jit_wasm.vs:9393-9411`). u8, u16, i32 and i64 are inline loads. **`mmap/f64`
  is not** (`w5-rung-opname`, `:3381-3384`: ops 40–47 are the integer arms only): 2,759 ns and 6.5 boxes a read — a
  flat float64 column cannot be read unboxed today.
- **The two emitters agree**: `VS_UNI_FRAME=bytes` and the default backend give the same bytes allocated on every row
  and times inside the box's noise. `VS_UNI_FRAME=why` names one gap in the whole program, the `ns` form
  (`UNI-GAP w5-emit-typed: type 1313755936`): no defn here fell off the typed frame. The slow rows are typed frames
  compiling boxed code, not fallback frames.
- **`defmacro` is refused by the default compile**: `X 2 0 1489 macroexpand: the macro cm.u16/u16m is not loaded — a
  user macro expands only through its own fn, loaded into the running compiler (THE SESSION; the CLI's session
  compile)`, rc 75 (`t3/u16.compile.err.macro-refused`). The "macro" row above is the expansion written by hand.

**Type hints, casts, unchecked math, `definline`, `^:pure`** (source `t4/hints.vs`; every nth row carries the argument's
box as well as the sum's — §3 point 2 — so read them against each other):

| `(recur (inc i) (+ s (nth v (bit-and i 1023))))` and its variants | ns/op | `-C inlining=y` | B allocated/op |
|---|---:|---:|---:|
| plain | 1,632 | 1,282 | 191 |
| `(long (nth …))` | 1,618 | 1,302 | 191 |
| `^long (nth …)` | 1,589 | 1,261 | 191 |
| `(let [x (long (nth …))] …)` around the recur | 1,601 | 1,224 | 191 |
| `(let [^long x (nth …)] …)` around the recur | 1,560 | 1,149 | 191 |
| `unchecked-add` | 1,724 | 1,302 | 191 |
| `(int (nth …))` | 1,761 | 1,510 | 191 |
| the add in a `definline` | 1,583 | 1,284 | 191 |
| loop locals initialised `(long 0)` | 1,590 | 1,208 | 191 |
| the add in a helper `(defn add-h ^long [^long s ^long x] (+ s x))` | **6,975** | 5,699 | 1,023 |
| the sum kept under 1,024 (`bit-and`), so only the argument's box is fresh | 874 | 623 | 157 |
| doubles: plain / `(double (nth …))` | 2,009 / 2,075 | 1,454 / 1,645 | 191 |
| a real call of a `^:pure` fn / of the same fn unmarked | 23.5 / 23.7 | 16.1 / 15.7 | 0 |

- **No hint, cast or unchecked op brings a boxed number into the rung.** Every variant allocates the same 191 B. The
  rung has no producer that takes a boxed operand (`jit_wasm.vs:3444`: `long` is typed only over an operand that is
  already a rung long; `double` has no arm).
- **A `^long` hint costs 4–7×.** The analyzer lowers a parameter hint to `(loop [s (long s) x (long x)] body)` and a
  return hint to `(unchecked-long (loop [s s x x] …))` (`analyzer.vs:1737-1785`): two loops with carried boxed locals
  and three conversion rows a call — `t4/H-param.txt`: `num-long/1` ×2, `num-add/2`, `num-ulong/1`, `r.cy` ×5,
  `r.so` ×4 — seven materialized scopes an iteration (class 5: 1,399,743 for 200,000 iterations).
- `^:pure` changes nothing (the emitter's purity is its own proof, `w5-sc-pure?`); `definline` is a `defn`.

## 6. THE INLINER's rules, and the rung's (read)

**THE INLINER** (`src/vs/kernel/wasm/program_runtime.vs:15499-15966`) is a pre-pass of the compile in the program
runtime (`clobox` → `il_root` → `il_walk` → `il_call`), not a wasm-level inliner.

- *A template* is a top-level `(defn f [p…] body)`: at most 8 params, each a plain local (no destructuring, no `&`,
  `:15911-15926`); not `^:dynamic` / `^:redef` (`:15909`); at most 256 IR nodes in a program's own namespace, 64 in a
  `vs.` namespace (`:15930-15931`); every node a literal, local, name, var ref, quote, call, `if`, `do`, `let`, vector /
  set / map literal, `loop`, `throw`, a `recur` inside its own loop, or — a program's own namespace only — an interop
  form (`il_size`, `:15626-15678`). Never `fn`, `letfn`, `try`, `set!`, `def`, `new`, the fn's own name, a free local.
- *Multi-arity is split first* (`boot.vs:537-540`, `masplit-all`), and the first def of a name keeps the template key
  (`:15952-15958`): the FIRST arity is copied at its argument count, the others are called. Measured (§3): a
  two-arity defn's first arity ran as a rung loop, 0.7–0.9 ns.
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
  compiled as the row call over BOXED operands — each operand boxed first, the answer a new box.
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
  every scope, so inside a fn body or a loop iteration it is a fresh block (`program_runtime.vs:18123-18153`). A Double
  is boxed twice — `r.bf` then `vs.core/num-double` (`jit_wasm.vs:4405-4412`) — two blocks, except an integral value
  under 4,096 (`:18157-18166`).

## 7. Where the instructions go — a fuel-sampling profile (measured here, Nov 16 2026, 12:23–12:29 AM ET)

**The instrument.** wasmtime's fuel counts executed wasm instructions; a run given F units traps when they are spent
and the trap's backtrace names the stack. `bin/fuelprof.py` finds a run's total fuel T by doubling and bisection, then
runs the module at 32 fuel values spread evenly over 20 %–95 % of T and tallies which functions were on the stack.
The linked module names its program functions but not the kernel's; `bin/kmap.py` names those by matching each
unnamed body to `kernel.wasm`'s (exports by name, private functions by their place in the source file between two
exported neighbours). It attributes INSTRUCTIONS, not nanoseconds: it is blind to cache misses and to what an atomic
costs. 32 samples: a share near 50 % is ±9 points at one sigma, a share of 6 % is two samples. One loop a program,
400,000 iterations (`t5/fs_*.vs`; `t5/batch4.named.log`; `tables/batch4-fuel-profile.md`).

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
map read**. (The rung form of the same u16 read was not profiled; it runs in 17 ns, §5.)

What it says:

- **In the three "read + sum" loops the read is 12–22 % of the work. More than half is the close of the iteration's
  scope.** A number box is allocated; that makes the scope materialize its log; the recur's `r.sc` closes the log —
  per noted block a descriptor lookup, two flag takes, a freeable test, then `free_block_off` — frees the log's own
  128-byte chunk, and runs the flush.
- **`free_block_off` is the single heaviest function: 22–47 % of all instructions, for two or three frees.** It is
  deep rather than long: `tl_forget` → `tl_desc` → `region_in_foreign_run`; `free_block_off_dispatch` →
  `region_foreign_p`, `page_of` twice, `read_class_idx`, `free_on_owned_page` → `page_no_queue` →
  `bitmap_free_in_page_plain` → `read_bm_off` / `read_data_off` / `read_block_size`, `fl_push`; then
  `track_free_bump` → `page_of` again (`alloc.vs:3343-3356`, `:3358-3420`, `:3647-3695`). The innermost frames of the
  samples are these accessors — the `read_block_size` family 12–22 % of self samples, `tl_desc`, `tl_page_of_desc`,
  `page_of`, `tl_col`. `tally.vs:255-262` records the same reading from a wasmtime guest profile of Oct 28 ("the cost
  was the calls, not the arithmetic; wasmtime inlines nothing by default"), and §3's inliner column is its size here:
  1.3–2× on every boxed row.
- **A boxed accumulator costs a `tally_keep_set` and a flush every iteration** (19 % + 22 % of the `nth` loop): the
  carry scope holds the new sum and drops the old one, which the next toss's flush frees.
- **The map read is the one row where the read itself dominates** (81 %): two probes (`r.cp` 22 %, `r.g` 12 %), each
  minting, hashing (`xxh3_128` 12 %) and freeing its key, inside three nested compiled frames of `vs.core`
  (`prog--get--2` → `-c2-get3` → `prog-h-ident-key?`), each with a scope of its own.
- The harness's own allocation tracking (`vs.memstat` laps are armed during the timed call) is two of 32 samples in the
  boxes-only loop (`track_alloc_bump`, `track_set`). Phase 1's untracked reading of the helper row (1,072 ns) and this
  harness's (1,067–1,079 ns) agree, so it does not move the table.

*(pending: §8 the clean per-operation table and batch 2b, §9 the ranked change list)*
