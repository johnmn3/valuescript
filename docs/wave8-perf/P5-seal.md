# P5 — seal at the crossing, not at construction (wave-8 prototype)

Agent P5, 2026-11-30. Branch `perfc/p5-seal`, cut from `3bfc095ecd414e0f658367a8ec2f037c592c676c`. Plan:
`perfc/wave8-scope:docs/wave8-perf/PLAN.md` §2 M2, §3 P5. A prototype for a ruling, not a landing.

## 1. The crossings — who reads a block's seal, and when (step 1, read at the pin, no build)

A block's seal is its SHA field (own header 32..63) plus the seal-equality bits in FLAGS (extcid-v3-format.md §2.1,
§2.3, §2.6). A slot carries a child's image at its own 32..63; "zero while deferred" is already the format's word for
a slot (§2.1) and, since U1 (2026-10-25), for a pending vector block. Every reader below is classed: does it need the
seal there, and can it seal there on demand?

| # | reader (file:line at the pin) | what it reads | needs the seal? | on demand? |
| - | ----------------------------- | ------------- | --------------- | ---------- |
| 1 | `_slot_image` (eve.vs:4302; tier 1 copies the child's SHA, :4336) — every parent slot image: `slot_store` (eager), `slot_store_root` (atoms), `eve_child_image`, kmap.vs `tkr` (:91, the map-key canon `[4][sha]`), `_ser_deferred` (:1737, a parent's seal folding a deferred slot), hamt.vs `_cc_slot` (:3558) | the child's own SHA + its seq bits | yes — this is identity | **yes, and already does it** for pending vectors (`vec_seal_pending`, :4325) and structs (`sstruct_seal_pending`, :4327). P5 generalizes the first call. |
| 2 | `slot_store` (eve.vs:4219) — every builder's write of a child reference | calls #1 eagerly | **no** — a reference is not a crossing | it may write the slot DEFERRED (zero image) — the defer flag's path since L14 C5; P5 takes it whenever the child is pending |
| 3 | `eve_seal_eq` (eve.vs:4787) — `=` of two roots (program_runtime.vs:26760, :26801, `rt-seal-eq` :26874) | both roots' SHA and FLAGS | yes, to decide by seal; a zero SHA already answers -1 (walk), so it is correct without | yes: seal both, once, then compare (P5 does; `=` stays O(1) after the first) |
| 4 | `eve_val_eq` (eve.vs:5046) | reaches #3 and #1 per element | as #3 | through #1/#3 |
| 5 | hmemo.vs `hmemo_has` / `_hmemo_entry` (:57, :75) — `hash` of a collection (program_runtime.vs:13572) | the root's SHA as the memo key | no (a pending root is simply not memoized — the code already says so, :55) | yes: P5 seals first, so the memo works as when every root was sealed |
| 6 | atom.vs `extcid_digest_equal` (:274) — an atom's CAS; staging slots minted by `slot_store_root` (eve.vs:4239); `_extcid_resolve` (:313) resolves a pending var-root slot in a copy | slot SHAs | yes — the CAS key | yes, through #1: `slot_store_root` images eagerly, which seals a pending value then. Var roots are already deferred (`slot_store_root_deferred`, Landing C) |
| 7 | attest.vs `seal_block_attested` (:65) / `root_stamp` (:94) | write the band; ATTESTED blocks are sealed by `seal_block` | a record: yes, at its write | an ATTESTED block is never deferred (seal_block's arm is inside the not-ATTESTED test); `root_stamp` never touches the SHA, its `prev` digest comes from the atom's slot (#6) |
| 8 | attest.vs `eve_seal_verify` (:132) — a gate or a second process checking a record | recomputes and compares with the header SHA | yes | yes: P5 seals a pending block first (else a pending root would verify false) |
| 9 | hamt.vs `_cc_seal` (:3530) — the canonical-form verifier, eve's adopt row | the block's SHA vs a recomputation | yes | yes, already called `vec_seal_pending`; now the general seal |
| 10 | the wire: `eve_block_image` (eve.vs:3224) | walks the image, deferred slots filled (`_ser_deferred`) | the children's images, computed by the walk | yes (#1 inside the walk) |
| 11 | the wire / disk in `.vs`: `vs.merkle` `node-sha` (merkle.vs:142: "a pending one sealed first" through `rt-child-image`), `vs.meter.input` (:239 `seal-hex`, :333 fills a zero slot band), `vs.base.net.{pages,walk,blobs}` | raw header and slot bytes | yes | merkle.vs and meter's slot fill already handle zero (U1); **`meter/input.vs:239 seal-hex` reads a block's own SHA raw** — a pending root reads zero there; its test (`meter_input_test.vs`) is in §4's list |
| 12 | program_runtime.vs `rk_slot` (:29512, `rt-kstat-slot`, the `child-sha` diagnostics core.vs:22099) | a child's own SHA, raw | diagnostic | not changed in the prototype (it would need a new kernel import); a pending child reads zero here |
| 13 | eve.vs `eve_slot_resolve` (:3771), `_adopt_slot` (:3284) | a zero slot SHA means "no content reference" | n/a — addressing, not identity | unchanged: a deferred slot keeps its INNER_OFFSET |
| 14 | the policy evaluator (aegis claim gate) | FLAGS / extension bands of records and roots (extcid-v3 §2.5) | records: ATTESTED (#7, never deferred); roots: `old_key`/`new_key` are atom slot digests (#6) | yes |

**What the inventory says:** every crossing already goes through one of three doors — a parent's slot image (#1), `=`
by seal (#3), the atom's slot (#6) — plus the hash memo and the verifiers. The format already has PENDING (zero SHA)
and two on-demand sealers for it (vectors, structs). Nothing a builder does needs a block's own digest.

## 2. The prototype (step 2)

Kernel ports only (`src/vs/kernel/wasm/{eve,hamt,hmemo,attest}.vs`); no corpus file, no tally, no read guard, no
number representation. Every function count and splice position is unchanged (kernel.vs: "every existing function
keeps its index"): `coll_pending_p` takes `vec_is_pending`'s place, `coll_seal_pending` `vec_seal_pending`'s.

- **Builders stop sealing.** `seal_block` leaves a collection block PENDING — a map root, a HAMT bitmap or collision
  node, a list root or node, a vector root or node (not only a vector under the defer flag, as U1 did) — by writing its
  SHA field zero (the builder initializes the field; a path copy or a reused block may hold a stale digest — rule 12,
  never a scrub). Deferred only when the on-demand seal would hash exactly what the eager one would: `_blk_payload`
  sizes it the same, or it is a vec node sealed by its stream (whose digest `_cc_seal` already holds equal to the
  general walk's). ATTESTED blocks are never deferred. Vector node appends stay pending (`_vec_defer_p` without the
  flag).
- **The UNSEALED state is the format's PENDING: SHA word 0 reads zero** — not a new FLAGS bit. FLAGS bits 12..31 "must
  be zero" (§2.3), and §2.1 already defines a zero SHA as "deferred"; a new bit would be a format change for no gain.
- **A reference to a pending block is a deferred slot** (`slot_store`: `coll_pending_p child 1` joins the defer flag's
  test), so building a parent never seals its child; a parent's seal folds it on demand (`_ser_deferred`, unchanged).
- **Each crossing seals on demand, once, race-safe** (`coll_seal_pending`): the PUBLISHED seal (`_sst_seal_publish`,
  K2 — the discipline structs use): the image hashed into call-local state, words 1..3 stored, word 0 last with one
  atomic store; FLAGS' seq bits by `_seal_bits_store`'s CAS loop — the same CAS discipline `_ats_claim` uses, so a
  racing claim's bits are kept. The pending test reads word 0 atomically. Two threads sealing one block write the same
  bytes; a reader seeing word 0 non-zero sees all of it. Called from: `_slot_image` (#1), `eve_seal_eq` (#3),
  `hmemo_has` (#5), `eve_seal_verify` (#8), `_cc_seal` (#9).

A transient, or any intermediate that never reaches a crossing, is never hashed.

## 3. The hand gate (before any build)

Shipped pair (`src/vs/kernel/wasm/valuescript.wasm` at the pin), wasmtime leg, one worker, `bench/perfc/p5_seal_rows.clj
5000`, load 3.7 on 4 cores, 5 timed runs after 5 warm-ups (receipt `bench/perfc/runs-2026-11-30/p5-gate-shipped.txt`):

| row | ns (median) | what it bounds |
| --- | ----------: | -------------- |
| map-assoc | 44,258 | the graded row |
| map-assoc! (transient: no per-op seal, no path copy) | 5,465 | the floor: seal + path copy + root ≤ 38.8 µs |
| vec-conj | 10,247 | the graded row |
| vec-conj-defer (the U1 defer flag: the vector already sealed lazily) | 7,228 | **the vector arm, measured: −29 %** |
| vec-assoc | 40,694 | |
| alloc-vec2 | 2,250 | |
| alloc-map2 | 16,386 | |
| x-eq (`=` of two sealed 1,000-key maps) | 491 | must not move after the first `=` |

**Expected delta, stated before the build** (basis: this gate + PLAN §2's samples — seal_block 43 % and
sha256_stream_update 32 % of map-assoc's samples; SHA compression 18 % of record-new's):
map-assoc 44,258 → 25,000–30,000 (−32 to −43 %); vec-conj 10,247 → ≤ 7,228 (−29 %, measured arm); vec-assoc down by
the same order as map-assoc (path-copied nodes, each sealed today; share not sampled); record-new down ≤ 18 %;
alloc-map2 / alloc-vec2 down, share unsampled. None of these reaches the JVM: the rest is M1/M4/M5's.

## 4. Proof that identity did not move (step 3)

`bench/perfc/p5_identity.vs` prints, for maps built five ways (assoc, into, reverse order, transient, through an
atom), vectors three ways, a list, nested values, a record, a set and maps of maps: each value's 32-byte slot image
and `hash`, the cross-representation `=` answers, collection-as-key lookups and a CAS. Run on the shipped pair
(eager) and on the P5 pair (lazy): **the outputs must be byte-identical**. Shipped output:
`bench/perfc/runs-2026-11-30/p5-identity-shipped.txt`.

Tests on the P5 pair (`VS_TEST_TIMEOUT=600 bin/vs test -v <name>`): attestation_test, attestation_branches_test,
merkle_eq_test, merkle_diff_test, merkle_sorted_test, merkle_phase5_cas_probe_test, canonical_form_test,
struct_value_digest_test, set_map_distinct_test, scalar_blocks_test, linear_accumulator_test, meter_input_test,
kcas_displaced_old_test, net_walk_test, net_fixtures_test, map_key_values_test, pscr_promote_pad_test.

## 5. Upstream first?

No. Vendored eve already seals at the crossing: `vendor/eve/src/eve/digest.cljc` ("Merkle Phase 3, eve half — the
digest cache"): a collection root's digest is computed on first need and latched write-once in a side block (payload
written, then a presence bit CASed), never at construction. The VS kernel's eager `seal_block` per node is the VS
side's own choice (ExtCID v3, the in-header digest); P5 brings it to eve's model. vendor/eve is not touched.

## 6. Not done in the prototype

- `rk_slot` (`rt-kstat-slot`) and `meter/input.vs` `seal-hex` read a block's own SHA raw: a pending block reads zero
  there (crossings #11, #12). Fix if ruled: seal in `rk_slot` (a kernel import) and read through `rt-child-image`.
- A deferred slot is re-imaged on every later seal of a node that copies it (path copies keep the slot zero). Cheap for
  a sealed child (tier 1 copies 32 bytes); measured only through the rows above.
- The U1 vector node stream record (incremental digest) is no longer used: a vector node is pending until a crossing
  and then sealed whole once.

## 7. The ruling needed

Should a collection value get its ExtCID digest only when its identity is first asked for (a parent's image, `=`,
`hash`, an atom's commit, the wire), instead of at construction — yes or no?

## 8. The port onto the tip (eve-release, 2026-12-06, John ruled 7:13 PM ET: land it)

- c620bb48be applied 3-way onto origin e965bd74fe: two conflicts, both at the on-demand seal calls (eve.vs `_slot_image`,
  hamt.vs `_cc_seal`), where the tip already had debc03671d's `list_seal_pending` beside `vec_seal_pending`. Resolved as
  `coll_seal_pending` then `list_seal_pending` (a no-op once the block is sealed). Commit c9633ab63d.
- Crossing #12 (`rk_slot`) fixed: it seals a pending child before copying its SHA (b010429910, not yet built).
- P5 pair `/scratch-esc/linkp5` (built from c9633ab63d, 10:02 PM ET, ARM-CHECK and UNRESOLVED-CALLEES CLEAN). §4 tests on it,
  22:03–22:39 ET: PASS attestation (82), attestation_branches (119), canonical_form (83), set_map_distinct (47),
  scalar_blocks (52), linear_accumulator (45), meter_input (124), kcas_displaced_old (12), net_fixtures (301),
  map_key_values (23), pscr_promote_pad (19). WALLED: merkle_eq (run: java.lang.Long/parseLong), merkle_diff (compile
  timeout 600 s), merkle_sorted (run: eve.net.bytes/unhex), merkle_phase5_cas_probe (compile: rt-kstat-alloc-bytes
  unresolved), struct_value_digest (run: vs.base.net.bytes/from-b64), net_walk (compile rc 1). Each WALLED reason is an
  unresolved name or a compile wall, not an answer. Whether the shipped builder walls them the same way is NOT VERIFIED yet
  (baseline job `/scratch-esc/job-p5-base.sh`, held behind ER-15 on heavy.lock).
- Identity (§4): not yet read. The first run used `VS_WORKERS=1`, which `bin/vs` now refuses ("use --max-threads"), so both
  runs exited with rc 2. The baseline job reruns it with VS_MAX_THREADS=1.

## 9. Crossing #11 in K-1 (agent B, disp-1207/k1, 2026-12-08)

- Baseline (VERIFIED, 2026-12-08 10:25 AM ET): the eight files of §8's tail run against main's eager pair 358502 (core-less,
  `VALUESCRIPT_PATH`) give `files=8 pass=2 fail=1 walled=5`. attestation and meter_input pass there. binary_abi (97/2),
  merkle_eq, merkle_sorted, merkle_diff, struct_value_digest and net_walk fail or wall on main as well. So the shipped
  builder walls §8's six the same way, and net_walk does not compile at all.
- On the K-1 probe 4c3a68352a636fcf, three regressions belong to P5, each a raw read of a pending block's own SHA:
  - net_walk: `walk-block!`, "its SHA is 0000…";
  - meter_input: 21 failures, every commitment all zeros, then `:node-band`;
  - attestation: 2 failures, the twins and the parents compared zero to zero.
- The fixes:
  - `pm_block_image` (`rt-block-image`, and so `-bin`) calls `coll_seal_pending` before it cuts the image, because the
    wire is a crossing (5fff9a57b4b).
  - `meter/input.vs` `opening` fills each zero slot band of the root and the path blocks from the kernel's image
    (`banded`, 235fe74fb08).
  - `attestation_test.vs` reads each SHA through `h/seal-verify` (58a0fb467f8).
- Results: attestation on the probe gives 82 passed, 0 failed (VERIFIED). The two kernel-side fixes need the rebuilt pair.
