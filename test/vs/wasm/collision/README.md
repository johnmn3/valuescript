# P-COLL-1 — HAMT collision-node guard

**Claim (gap doc §11):** VSv2's kernel HAMT handles true hash collisions via
collision nodes (`vs/src/vs/kernel/wasm/hamt.vs:900-1000`): `make_collision_node_kv`,
`collision_assoc` inserts at the key's order position, `collision_dissoc` removes
in place, `collision_split` for a foreign hash. VSv1's April kernel _trapped_ on a
true collision — VSv2 is ahead here.

**Why a static guard, not a WAT driver:** the test plan specifies a white-box WAT
driver linking the collision arms via a test-only export. That export does not
exist: the arms are `(wasm/defn-)` private, and the committed `kernel.wasm`
(exports only `memory`/`_start`) and `kernel-k1.wasm` (no `collision_*`,
`coll_*`, or `skip_to_kv` among its 526 exports) expose none of them. Adding one
is a kernel-source change plus a kernel rebuild — implementation-phase work, not
test work — and a true 128-bit xxh3_128 collision cannot be forced from VS code,
so no black-box `.vs` test can reach a collision node either. Per the plan's
can't-test list, this degrades to a review guard.

## Check

```
vs/test/vs/wasm/collision/check        # needs only grep; no wasmtime
```

It pins the collision section's presence in `hamt.vs` and its load-bearing
invariants: every arm defined, the ONE-CONTENT-ONE-BUCKET rule documented, and
`T_HAMT_NODE_COLLISION` dispatched in the node walkers. Exit 0 only when every
row passes. The day a test-only export lands, replace this with the WAT driver
the plan describes (build a 2-entry bucket, `collision_assoc` a third key,
`collision_dissoc` one, walk the bucket — all three keys readable, no trap).
