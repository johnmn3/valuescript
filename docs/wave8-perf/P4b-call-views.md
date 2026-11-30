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
pre-pass's first rewrite, 18601–18603). **Verified in the module**, not only from the counters
(`bench/perfc/runs-2026-11-30/p4b-inline-evidence.txt`). `bin/vs compile --debug` of the probe, then
`wasm-objdump -d`: neither of v0's two functions (func 10055/10056) calls `pair` (func 10041). Their calls are the
vector build (`k.vc`, `k.vp`), `num-inc` and the destructure's `nth/3`, which is `pair`'s body. v1 is the same size
to within 2 bytes. The only `call 10041` sites in the module are the by-value dispatcher `invoke/d1` (u0's `(g x)`)
and the thunk that passes `pair` as a value. The returned vector is therefore an IN-FRAME literal by the time
anything could rewrite it. The rewrite has to see it there:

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

## 4. Rows expected to move (stated before the venue measures them)

- **v0, w0** (the probe's crossing-a-known-call arms): ~2,000 → ~2.4 ns, 2 → 0 frees an op. This is the bar.
- **`alloc-vec2`** `(count [i i])` and **`alloc-map2`** `(count {:a i :b i})` (DIRECT reads): 2,900 and 17,628 ns →
  the loop floor. Their i is boxed past 65,535 (P3's), so expect ~150 ns at n = 100,000 (P4's unboxed-loop floor).
- **`record-new`** `(:b (R. i 2))`: no move. Records are not in this pass (§5).
- **Unknown callees (u0):** no move. This needs destination-passing (§5).

## 5. Status, and the 10:50 AM ET extension to every aggregate

The perf seat ruled (10:40 AM ET): build the pass in the pre-pass, after the inliner. John (10:50 AM ET) widened it
to every type. Written, on this branch:

- **The pass.** THE IN-FRAME VIEW, `dvw_*` in `src/vs/kernel/wasm/program_runtime.vs`, is called from `clobox`
  right after `il_root`. Its aggregates are a vector literal and a map literal whose keys are distinct keyword
  literals.
  - LET-BOUND form: L bound to an init that ends in the aggregate.
  - DIRECT form: the literal is itself the collection argument of the read.
  - The reads it serves: `(nth L i [d])`, `(count L)`, `(get L :k [d])`, `(:k L [d])`.
  - Each item becomes an ordinary let in a fresh slot. Items are evaluated in order, once. An absent key answers the
    default or nil. Every item, a boxed number included, stays the value it is: the emitter types it like any let
    (representation is P3's).
  - Escape rule: any other reference escapes, and so does any reference inside a nested `IRFn` (a capture) or under
    a boxed slot. The aggregate is then built exactly as before, once, where it was.
- **The tests.** `test/vs/destructured_view_test.vs` holds answers: 40 assertions, identical under JVM Clojure 1.12
  and on the shipped pair. `test/vs/destructured_view_alloc_test.vs` holds the allocation pin: n = 2,000 served reads
  free fewer than n/20 blocks, and the escaping vector still frees more than n. On the shipped pair its served
  shapes free 2 an op, so it fails there by design (`p4b-test-shipped.txt`). The known-callee map shape already frees
  0 on the shipped pair, so it pins answers only.
- **Records, not done.** `(:b (R. i 2))` needs R's field order at the pre-pass. The IR's `IRNew` carries only
  `classId` and `args`, and the deftype's field table is not an input of `clobox`. A record view is this pass plus
  that table: deftype's third construction (§1 (i)) should publish it beside the type. That is the next unit.
- **Destination-passing across a call (unknown callee, or a callee too big for the inliner), designed, not built.**
  The calling convention needs four pieces:
  - a second entry per eligible fn, `f$mv<k>`, whose wasm type returns k words (multi-value). Eligible means every
    exit is a width-k aggregate literal, through `if`/`let`/`do`.
  - the entry published beside the fn's Var. THE LINK binds a direct call to it the way it binds `u.d<n>` today.
  - a call-site rule: the callee is known and direct, and the result's only uses are served reads. Otherwise the
    ordinary entry is called and the vector is built.
  - for a by-value call (u0), nothing: the callee is unknown when the code compiles, so the vector is built.

Not done here: the kernel rebuild, the link and the measurement. They are a venue job (RUNBOOK), whose outputs are
`bench/perfc/runs-2026-11-30/p4b-venue-*.txt`.
