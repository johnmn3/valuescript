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

*(pending: §4 the clean per-operation table, §5 disassembly attributions and the fuel profile, §6 levers, §7 the ranked
change list)*
