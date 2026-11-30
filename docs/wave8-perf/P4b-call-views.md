# P4b — zero-allocation transfers between calls: the VIEW and destination-passing, not an arena

Wave 8, unit P4b. Branch `perfc/p4b-call-views`, cut from `3bfc095ecd414e0f658367a8ec2f037c592c676c`. Box `vm`
(4 cores), wasmtime 45.0.1, the shipped pair f7a16406. Times US Eastern. Receipts:
`bench/perfc/runs-2026-11-30/p4b-vec-return-{1,2}.txt`; probe `bench/perfc/p4b_vec_return.clj`.

## 0. What is ruled out, and why (in my words)

P4's §3 proposed a per-thread data stack whose ADDRESSES would be value words inside a scope, promoted to a counted
block on escape. That is an arena. Rule 12 allows a scratch region only if it (a) is a `ThreadUnsafe…` global of
the instance, never shared or published; (b) holds no value and no value reaches it: no reader, slot or count names
it; (c) is fully overwritten before every read, never zeroed; (d) is thrown away by its own thread, never adopted by
the allocator or the tally (`docs/memory-model.md` 131–143). "Anything that needs the tally, the epoch, or a free
list to know about it is an arena and is not built" (143). The persistent-scratch reading says the same: "No scratch
address itself ever becomes a value word" (172–173).

A stack address that is a value breaks (b). Every place a value can go must then ask "is this a stack address?" and
copy it out. That is every counted store, atom write, capture, keep and cross-thread post. P4 counted 121 kernel
hold/store sites. That runtime test is the arena's lifetime leaking into eve's model. Goose has no such test either.
It PROVES non-escape when it compiles, and it builds a result where the result will live (`docs/binary-native.md`
162–173). So this unit allows only two things. (i) A value that does not escape is never made: the compiler proves
it, nothing checks at run time. (ii) A value that does escape is made the ordinary way: a counted block, as today.

## 1. The two sanctioned mechanisms

**(i) The VIEW** (`binary-native.md` 28–36, 153–160, 194): a schema plus an offset over bytes that already exist.
It owns no memory and cannot be stored, only read or written into a builder. The analyzer proves it never escapes
its root (technique 1, 162–169). Where that cannot be proven, it is copied once at the boundary (`eve.bin/own`).
For a compound value between two calls, the bytes that already exist are the callee's operands and the caller's
locals. A "view" of a small literal is its schema (field i is element i) over those locals. Reading field i is a
local read, and nothing is built.

**(ii) DESTINATION-PASSING** (technique 2, 170–173: "built directly in its receiving storage, including through
calls and the selected branch"). The caller's receiving storage goes down to the callee, and the callee writes the
parts in place. For a destructured return, that storage is the caller's binding locals. wasm multi-value is one
concrete carrier: a second entry `f$mv<k>` returns k words in place of the vector. For a reducing pipeline, the
destination is the downstream step: each element goes to `(rf acc e)` with no intermediate collection (technique
3, 174–178: the fn is known when the code compiles).

Neither mechanism holds a value in scratch, and neither one adds anything the tally, the epoch or a free list must
learn about. The escape check runs when the code compiles. The fallback is today's code path.

## 2. Row by row: mechanism, what must be proven, what happens otherwise

| row (VS ns vs JVM ns) | mechanism | the static proof | otherwise |
| --- | --- | --- | --- |
| returned-and-destructured `(let [[a b] (f x)] …)` (this unit's slice; §3) | known callee: f is inlined, then a view of the inlined literal (scalar replacement). Unknown callee too big to inline: destination-passing through `f$mv<k>` | every exit of f's body is a width-k vector literal (through `let`/`do`/`if`); every use of the bound local is `(nth L <int literal> [d])` | the vector is built (unknown fn in a local; L stored, captured, returned further or passed on) |
| `(count [i i])` 2,900 vs 4.6 | view of the literal; `count` answers k | the literal's only use is core `count` (not shadowed) | built |
| `(count {:a i :b i})` 17,628 vs 4.9 | the same over an IRMap | distinct literal keys; only core `count` / `get` / keyword reads with a literal key | built |
| record `(:b (R. i 2))` 31,627 vs 10.5 | deftype's third construction: the record's view is its schema over the constructor's args; `(:b r)` reads arg 1 | R is a known defrecord, `:b` a declared field, r used only by field reads | built (passed on, assoc'ed, printed, stored) |
| mapcat, fn returns `[x (inc x)]`: 5.68 allocs an element | destination-passing into the downstream step: `(rf (rf acc x) (inc x))` | the fn is a literal or a template at a fused site (F6 / fold walk); every exit of its body is a vector literal | the ordinary mapcat: `concat` over the built vectors |

Every row has the same done bar. 0 allocations when nothing escapes. Clojure 1.12's answer whether or not anything
escapes. The value is still built when it escapes.

## 3. The hand gate (step 2): the returned-and-destructured 2-vector

The probe keeps every number below 65,536, so no boxed long is made. Whatever a row allocates is its vector.
n = 100,000, 3 passes, `VS_WORKERS=1`. ns/op are single readings from each pass; tally counts are per op.

| arm | shape | ns/op (6 readings, runs 1+2) | frees/op |
| --- | --- | ---: | ---: |
| v0 | today: `(defn pair [x] [x (inc x)])`, caller destructures | 1,835 – 2,561 | 2.0 (lost-attempt) |
| v1 | the literal at the binding site, no call (SBV's case; SBV is not in this tree) | 1,830 – 2,368 | 2.0 (lost-attempt) |
| v2 | **the hand shape**: one call answers a, the second value beside it, no vector | **2.31 – 2.58** | **0** |
| v3 | two scalar calls | 2.30 – 2.55 | 0 |
| w0 | today, 2-arg callee `[(+ x y) (- x y)]` | 1,842 – 2,530 | 2.0 |
| v4 | today, the vector escapes (kept as loop state): must be built | 3,076 – 3,367 | 2.0 (flush) |
| u0 | today, callee unknown (an fn in a local) | 3,312 – 3,626 | 2.0 (flush) |
| u2 | unknown callee, scalar answer (hand shape of a two-value return through a real call) | 140 – 192 | 0 |

The gate shows the gain. With a known callee: about 2,000 → 2.4 ns and 2 → 0 frees an op (~800×). With an
unknown callee: about 3,300 → 140–190 ns. All answers agree (1024; 3424).

**The finding that sets where the slice goes.** v0 costs what v1 costs, and both free their two blocks by the
caller's own scope toss (lost-attempt), not by a kept-into-parent flush as u0 does. So `pair` never runs as a call:
THE INLINER copies its body into the caller (`src/vs/kernel/wasm/program_runtime.vs` 15869–15890, run as the
pre-pass's first rewrite, 18601–18603). (Inferred from the counters; not read from an IR dump.) The returned vector
is therefore an IN-FRAME literal by the time anything could rewrite it. The rewrite has to see it there:

- **The analyzer cannot.** It runs before the inliner. SBV (grok/static-binding-vecs-z, a source rewrite in
  `vs-let-core`) sees `(pair x)`, not a literal, and keeps the vector. Making the analyzer see through the call means
  a second template store, plus a record edge the kernel inliner owns (`il_note`, THE TEMPLATE EDGE). That is a
  second inliner, and the fast loop would miss its edges. Rejected.
- **The emitter could, at cost.** Its let lowering (`jit_wasm.vs` 11633 `w5-emit-let-at`, and its twin
  `wasm/backend.vs` 2100) would carry a slot → element-locals map through binding typing, holds, scopes and every
  read of the local. That is two backends and the typing lattice. It is large, and it collides with P3's
  typed-entry work.
- **The home is the pre-pass, beside the inliner:** an IR → IR scalar replacement run right after `il_root`, over
  the root as the inliner leaves it. For each `IRLet` binding (L, I): I's tails are an `IRVector` of width k (through
  nested `IRLet`, the inliner's arg wrapper), and every `IRLocal` L reached by a full walk of the later inits and
  the body (nested `IRFn` bodies included: a capture is an escape) is the coll of `(nth L k' d?)` with k' an int
  literal (k' < k for 2-arg nth) or of core `count`. If both hold, the binding becomes I's own bindings, then
  `e0 … e(k-1)` (fresh slots, `il_fresh`) bound to the items in order. Each `(nth L k' d)` becomes `e_k'` (or d when
  k' ≥ k), and `(count L)` becomes k. Any other reference keeps the vector exactly as today. This one pass also
  covers v1, the in-frame case SBV covers today at the source level, and alloc-vec2's `(count [i i])`. It is a kernel
  port (`program_runtime.vs`): kernel-rebuild 1,236 s + link (`toolchain/prices.tsv`), over the RUNBOOK's 20-minute
  line, so it is a venue job.

## 4. Rows expected to move (stated before any compiler change)

A post-inliner scalar replacement, as specified in §3:

- **v0, w0** (the probe's crossing-a-known-call arms): ~2,000 → ~2.4 ns, 2 → 0 frees an op. This is the bar.
- **prim_rows `alloc-vec2`** `(count [i i])`: 2,900 → the loop floor. Its i is boxed past 65,535 (P3's), so expect
  ~150 ns at n = 100,000, the floor P4 measured for the unboxed loops.
- **No other prim_rows row.** No row returns a vector through a call. The map, record and mapcat rows (§2) need the
  same pass widened to IRMap, IRNew and the fused mapcat step. They are not in this slice.
- **Unknown callees (u0)** do not move. A multi-value entry needs a known direct callee too large to inline. That
  case is not measured here.

## 5. Status

Done: the design (§0–§2), the hand gate and its receipts (§3), the expected rows (§4). Not done: the pass itself, its
deftest (answers = Clojure 1.12's, with the escape cases: stored, captured, returned further, passed to an unknown
fn, a non-literal index, 2-arg nth out of range), and the probe pair. The brief named the analyzer or the emitter
as the place to implement. §3 shows the analyzer cannot see the case and puts the work in a kernel port. That needs
the perf seat's decision (§3, last bullet) before any code is written.
