# VS temporaries — L21 red-first tests

Implements the L21 plan §2. The model is eve's
([`vs/docs/memory-model.md`](../../../docs/memory-model.md)); the ruling for frames is the operator's (B) of 2026-10-17:
last-use frees of values the frame made (scope and last use), extended by a per-function "returns a fresh value" bit,
no runtime count, no ledger tier for frame positions.

- `lu_frees_test.vs` — C3/C4/C5 at the language level: kept bytes per iteration of a let-bound literal, a map literal,
  a fresh fn's result and a recur supersession, each ≤ 64 B; a conj chain past 1,088 reads back whole; a dropped
  literal's element survives. Red on the committed builder: §1's 2,241 / 8,001 / 10,816 B and cc2's use-after-free.
- `lazy_seq_in_loop_unit_test.vs` — a lazy seq over a vector made inside a unit is reclaimed at the unit's end
  (§9 M16). Red on main's builder: 1,000 runs of `(first (keep f [1 2]))`, each in a
  unit, leave +2,017 blocks of 576 B (the control, an empty unit, +17); vs.host's await shape the same. vs.host no
  longer makes that shape (its loops test counts and scan by reduce, f2623b1cb); this pin is the kernel's.
- **C1** runs on eve's tree, outside ``vs test``: <eve-on-vs>/run.sh /tmp/evs l4c1``— l4's write (eve.map-core
  through eve.slab-io, the walk, the free) 100,000 times with a``vs.memstat`` snapshot every 10,000. PASS when the run
  completes and live VS-slab bytes at 50,000 and at 100,000 differ by less than 1 MB (``L4C1 C1 PASS|FAIL` is its last
  line). l4 replaces l5 here: L19 retired l5 and its direct-slab experiment, and l4 now runs the same HAMT functions on
  eve's real direct path.

```
$ VS_TEST_DIR=test/xfail/vs-temporaries bin/vs test                                        # before: FAIL
$ VALUESCRIPT_PATH=<scratch>/gen1.wasm VS_TEST_DIR=test/xfail/vs-temporaries bin/vs test  # after: PASS
$ VALUESCRIPT_PATH=<scratch>/gen1.wasm <eve-on-vs>/run.sh /tmp/evs l4c1                # C1
```

**Status (EM0, 2026-10-18 ET): the last-use pass these pins wait for is in EM7, not on main.** L21's last-use commits
(`230b271` ruling (B) A1–A3, `2fdb0a1`) were attributed a suite red by EM0's C8 bisect and folded into EM7 by the
collation: on L21's scratch gen-2 (`7d6eb0a5`) `(java.lang.StrictMath/IEEEremainder 10.0
3.0)` traps in `-fmod` (pkt_a6a_math_test WALLED) and answers `1.0` once `-fmod`'s `emx` / `emp` escape the A1 drop.

**EM7 (2026-10-19 ET): that red is an emitter defect the A1 wrapper exposed, not a use-after-free.** On main's builder,
with no drop anywhere, `-fmod` with build 1's wrapper and `(count emx)` in place of the drops traps the same way
(`v_*.vs`): the wrapper's `let*` local shares a dead loop local's wasm slot,
`w5-demote-type` makes that local a FLOAT box, and the numeric compare read the box's f64 truncated to i32 (`integer
overflow` at z = 5.6e15). Fixed at the producer in both framers (`jit_wasm.vs` w5-emit-call-cmp, `wasm/backend.vs`
d-emit-call-cmp). The pass is EM7's; `fresh-call`'s count assertion
reads `(dec n)`, Clojure's answer (`(pick x 0)` is `[0 x]`).
