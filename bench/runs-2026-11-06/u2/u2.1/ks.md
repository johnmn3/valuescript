# U2.1 lane KS — the kernel sources (report)

_Written 2026-11-06, finished 9:20 PM ET, on `claude/vs-1brc-o4c` at 1c7cdb622, working tree only (nothing committed: the
integrator commits, runs the one `KERNEL_KEYSTREAM=1` kernel-rebuild, the probe pair and the landing). Frozen list
`u2/U2.1-CHANGES.md` §1a (K2 and K4k out); brief §3 lines 670-863 under its §0 corrections. No mint, link, land or test
suite was run. Line numbers below are the working tree's._

## 1. What changed, row by row (file · form · line), and the rig case the integrator runs

| Row     | Change (file:line, form)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | Rig case on the rebuilt kernel (its reading on the check run's own kernel: §2b)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| ------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **K3**  | `tally.vs:755-771` `tl_value_form`: `(wasm/= lo 1145259090)` ('RDCD', the one-slot FORM frame of `reduced`) joins the value-form list, beside 'set ' / 'strm' — a literal, as 'vsx ' is (the census row `retire.vs:175` asked for a global only "if a kernel arm names the key"; none does). No other tally edit: `tl_freeable` (:814) reaches it through its last line `(tl_formp b lo)` and `tl_edges`' generic FORM arm walks slot 0 as the one edge — `u2/reduced-census.tsv`'s nine tally.vs dispositions, read and held.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | `kernel_direct_tally.py t10` — new case `t10_reduced` (`wasm-threads/tests/kernel_direct_tally.py`, after `s_unwind`): in a kernel scope, an RDCD frame holding a 20-entry map, and a reduced of a reduced of a fresh box; asserts `tally_reads` = 1 on all three frames, nothing freed while the scope is open (a churn reuses freed slots), and after the toss every frame and every block of what it holds freed, `unheld` 0. RED before K3 by construction (unlisted 'RDCD': `tl_rawformp` walks the slot when held, `tl_freeable` refuses the frame). Not runnable until the port takes K6a's operand (open item 1); its substance PASSes as a kernel-only probe (§2b). |
| **K5**  | `eve.vs:2400-2422` `_pscr_backstop` (new, `defn-`): bounds first in `tl_desc`'s order (v ≥ HEADER_SIZE so the base cannot wrap; 4-aligned; v ≤ memory − 32), then the region base by mask (region- and 64 KiB-aligned, so +0..+11 lie inside the memory), its +0 = 'FRGN' 1313296966 and +8 = 'PSCR' 1380143952 → `unreachable`; anything else returns. Called in the d = 0 branch of `tl_hold_d_u0` (`tally.vs:1331`), `tl_hold_d` (`tally.vs:1366`), `tally_permanent`'s `tl_is_block` = 0 exit (`tally.vs:1600`), and in `eve_region_bind`'s body `_hold_bind_at` (`eve.vs:2435`) on its no-adopted-page path, before any byte is read as a closure (so a scratch capture traps too). Plain loads: a non-page region base is raw under the keystream (ks.vs class (b)); `tl_desc` and `region_adopted_base` already read that base.                                                                                                                                                                                                        | `kernel_direct_pscr_backstop.py` b1-b4 (trap) with b5 (FRGN-only run answers 0) and b6 (no out-of-bounds trap past the memory or on an odd address) staying PASS. Cost bar ±2 % on a hold-heavy microbench: the integrator's (not measured here). Scratch kernel: 7/7 PASS (with `globals_per_instance`).                                                                                                                                                                                                                                                                                                                                                                    |
| **K6a** | `sstruct.vs:49` `(wasm/global SS_T_I64 5)`; `:51-58` `ss_type_size` / `ss_type_align` answer 8 / 8 for code 5 (the 64-B ref arm before); `:245-255` `struct_alloc [shape flags]` writes the flags byte @+257 from its operand (PLAN.md §2.B 2, "the constructor writes the flags"); `:275` `struct_get_i64`, `:299` `struct_put_i64` (exports, as the f64 pair); header comments :11-13, :30-33. `struct_get` / `struct_put` already trap on a type they do not hold, so a code-5 field asked through the i32 pair traps.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | `kernel_direct_sstruct_tuple.py code5_alloc_flags`. Adapter: `K.salloc` passes the flags when `struct_alloc` takes two operands; the case now passes 0x81 and also requires flags@257 = 0x81 and an i64 round trip (put −2^40−7, get it back, the raw 8 bytes @+264). **Its GREEN also reads `sst_alloc_t`'s params in program_runtime.vs (≥ 4) — a port + corpus edit not in this lane: open item 1.** Scratch kernel: RED on that one line only.                                                                                                                                                                                                                           |
| **K6b** | `eve.vs:1484-1527` THE PENDING STRUCT SEAL: `_sst_is_pending` (a slab struct — CID word 0, own offset @+16, tag 0x1A, allocation ≥ 288 B — whose SHA is all zero; the cheapest test, word 0, leads) and `sstruct_seal_pending` (seal_block over the body, payload stride − 1, the defer flag off and the walk's seal-bit accumulator kept across it, as `vec_seal_pending`); `eve.vs:4235` `_slot_image` calls it beside `vec_seal_pending`, so tier 1 copies the content's SHA; `eve.vs:3882-3906` `_ser_struct` + `eve.vs:3965-3966` `_ser_walk`'s T_SSTRUCT arm: the image is [tag][flags][pad][shape] then each field's own bytes in shape order, a REF field as its slot's 32-B image — the alignment gaps and the tail padding (stale bytes no builder writes, rule 12) left out, so equal content seals equal. Structs are never on the wire (`_blk_payload` answers −1 for 0x1A), so only seals change.                                                                                                                               | `kernel_direct_sstruct_tuple.py pending_seal` (A == A′ ≠ B, all non-zero, A's own SHA non-zero after the store). Scratch kernel: GREEN.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| **K6c** | `hamt.vs:3015-3340` `hm_build_entries(pairs, n)` (export; `pairs` = n × [key_off][val_off], hm_assoc_off's operands; a repeated key keeps its last value) and 16 `_hb_*` helpers: each key hashed once (xxh3_128 of `key_canonical_span`) into a 24-B record [hash 16][input index 4]; an in-place heap sort by the hash in SLICE order (the lowest differing bit p fixes slice p/5, ordered by `mask_hash`), then key bytes (`coll_key_before`), then input index; one recursive pass: a run of one key inline, a run of one full hash a bucket in key-byte order (`alloc_collision_shell`, last value of each key), any other run a child at shift + 5; children first, every slot by `slot_store` (`write_extcid_local`), every node sealed once; the root as `hm_assoc`'s (class 7, count = distinct keys, sealed). The work block (call-local, `alloc_block` / class 15 via `alloc_node`, freed before return) failing, or a node past 65,535 B, falls back to the assoc chain (`_hb_chain`; PLAN.md "falls back to the generic build"). | `kernel_direct_hm_build.py build_413 build_10000 canonical`. Adapter filled (`entry_call`: the pairs in one claimed region). **Rig defect fixed:** `ROOT_SHA_OFF` was 80 = `EXTCID_SPEC_ID_OFF`, zero in every map, so U2.0's "SHA equal" never compared anything ("a SHA cell reads 0 until the seal" was that field); now 32 (`EXTCID_SHA_OFF`), and `canonical` requires the equality (`same is True`), as the frozen row demands. Scratch kernel: 3/3 GREEN, the SHA equal at 413 and 10,000.                                                                                                                                                                            |
| **K6d** | `vec.vs:1634-1695` `vec_from_slots(slots, n)` (export; n consecutive 64-B element slots as `slot_store` writes them) + `_vfs_leaf`, `_vfs_build`: `vec_pack`'s strict shape over a flat source (tail = last ((n−1)&31)+1, trie `vec_strict_shift(T)` deep, left-packed), each leaf fresh (`alloc_vec_leaf`, slots copied, `vec_leaf_hash`), each node sealed after its slots, the root by `write_vec_root`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | `kernel_direct_veclin.py from_slots`. Adapter filled (`from_slots_call`: the slots staged by `slot_store` in a class-15 block of a fresh coalescing page — a bare claimed region carries no page class and `slot_store`'s room check would trap); GREEN = count n, every element back through the trie, `vec_check_canonical` 0, the root digest at **+32** equal to the vec_conj_off chain's (this case reads +32: the module's `ROOT_SHA_OFF` 80 is the spec-id field); run alone it now exits 0 on GREEN. Scratch kernel: GREEN at 413 and 10,000.                                                                                                                        |
| **K6e** | `thread_word.vs:89-136`, appended LAST: `ThreadUnsafe_THW_PSCR_HEAD`, `_RUN`, `_TOP`, `_END`, `_FRAME`, `_REGIONS`, `_PEAK` (the two `stats` counters) and a zero-arg getter / one-arg setter export pair for each (`thw_pscr_head` / `thw_pscr_head_set` …), as `thw_txn` / `thw_txn_set`; rule 12's four clauses written in the block's comment.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | `kernel_direct_pscr_backstop.py globals_per_instance` (its getter is called with no operand and its setter with one: this pair shape is what it reads). Scratch kernel: PASS.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| **K6f** | `kernel/wasm/lazy.vs` deleted (232 lines: 14 functions — 12 exports — and 15 globals); `kernel.vs` drops `[vs.kernel.wasm.lazy :as lz]` and `lz/body` (a two-line note in its place, :109-110); `serial.vs:94-103` (was :94-117) — the TAG_SEQ / TAG_CONS comment rewritten: the retired carrier's two wire tags stay RESERVED (globals and `serial_sizeof` arms kept; nothing in the tree writes or reads them — grep: `serial_*` has no caller outside serial.vs now), header :10-12; `eve.vs:4125-4126` a comment no longer names `lazy_stage_local`. No other build line names lazy.vs (grep of scripts/, toolchain/: none); `runtime.vs:4006-4013` are comments, as the frozen row says, and are not mine.                                                                                                                                                                                                                                                                                                                               | `scripts/check-import-dag` (reads wasm bytes: not run, per the task); the runtime leg. Scratch kernel: the 12 lazy exports gone, no module imports any of them (sources and the installed runtime.wasm / valuescript.wasm / valuescript-core.wasm).                                                                                                                                                                                                                                                                                                                                                                                                                          |

## 2. How it was checked, with the exact output

Static checks first (1-6), then the one driver run (7, §2a) and the rig cases on the kernel that run stitched (§2b, §2c):

1. **Parenthesis balance** of every edited source (`scratchpad/parens.py`, strings and `;` comments excluded):
   `tally.vs: balanced` · `eve.vs: balanced` · `sstruct.vs: balanced` · `hamt.vs: balanced` · `vec.vs: balanced` ·
   `thread_word.vs: balanced` · `serial.vs: balanced` · `kernel.vs: balanced` (and HEAD's hamt.vs, the checker's control: balanced).
2. **Form inventory against HEAD** (`scratchpad/forms.py`, each `(def … '[…])` body's top-level heads):
   ```
   now   tally.vs body 266 {defn 49, defn- 119, global 98}      HEAD 266 {49, 119, 98}
   now   eve.vs body 292 {defn 65, defn- 118, global 108, tag 1} HEAD 288 {64, 115, 108, 1}
   now   sstruct.vs body 40 {defn 20, defn- 6, global 14}       HEAD 37 {18, 6, 13}
   now   hamt.vs body 121 {defn 28, defn- 67, global 26}        HEAD 104 {27, 51, 26}
   now   vec.vs body 68 {defn 14, defn- 34, global 20}          HEAD 65 {13, 32, 20}
   now   thread_word.vs body 43 {defn 26, global 17}            HEAD 22 {12, 10}
   now   serial.vs body 25 {defn 9, global 16}                  HEAD 25 {9, 16}
   ```
   exactly the forms added (eve +1/+3, sstruct +2 defn +1 global, hamt +1/+16, vec +1/+2, thread_word +14 defn +7 global).
3. **Every call, its operand count, every global** in the 575 definitions of the edited files, resolved against the whole
   kernel module set kernel.vs requires (`scratchpad/calls.py`): `functions 1736, globals 846, defs checked 575` / `bad: 0`.
   The checker's own controls: a planted `(_hb_run_kind pairs w r)` and `SS_T_I65` read
   `BAD hamt.vs _hb_node: _hb_run_kind takes 4, called with 3` and `BAD sstruct.vs ss_type_size: unknown global SS_T_I65`;
   over the whole set it reads 20 findings, all pre-existing in `field_bn254.vs` / `merkle.vs` (calls into poseidon2's
   composite body the checker does not parse), none in an edited file and none naming a lazy.vs symbol.
4. **Wasm op arity** (binary ops 2 operands, unary 1, `wasm/if` 2-3 parts; `scratchpad/ops.py`): `op-arity findings: 0` (HEAD 0).
5. **The four-byte tags**: `'RDCD' 1145259090 0x44434452` · `'FRGN' 1313296966` · `'PSCR' 1380143952 0x52435350` (the
   rig's `PSCR`) · `'FORM' 1297239878` (tally.vs `TALLY_FORM_MARK`).
6. **The rigs compile**: `python3 -m py_compile` on the four edited rigs: no error.
7. **The kernel-rebuild driver**, run once (`cd vs && KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=…/scratchpad/ks-check timeout 590
   bash scripts/kernel-rebuild …/scratchpad/ks-check/kernel.wat`, log `scratchpad/ks-check.log`): see §2a.

## 2a. The driver run

Run once, at the end, 9:06:36 → 9:14:26 PM ET (470 s, inside the 590-s cap), wasmtime 45.0.1, the box at load ~0.8 on
4 cores. Every line it printed (`scratchpad/ks-check.log`):

```
kernel-rebuild: KERNEL_KEYSTREAM=1 (kernel leg — K1: fragments run with --keystream)
kernel-rebuild: driver compiled + linked in 63 s (5056839 B)
kernel-rebuild: 1767 function bodies (10 s per fragment run)
kernel-rebuild: wrote …/scratchpad/ks-check/kernel.wat (3076798 B, 45 windows) in …/scratchpad/ks-check
# rc=0
```

So every kernel source compiled into the driver (lazy.vs absent from its prelude: `pre.vs` holds no
`vs.kernel.wasm.lazy` ns), and — further than the check asked — every one of the 1,767 bodies transpiled in its
`--keystream` window with no split (no `.failed` window), and the preamble and exports fragments were written. The new
and edited functions sit in the windows the source order predicts and each was found by name in its fragment:
`_sst_is_pending`, `sstruct_seal_pending` (fns-240), `_pscr_backstop`, `_hold_bind_at` (280), `_ser_struct`, `_ser_walk`
(320), `_slot_image` (360), `_hb_rec` … `_hb_run_end` (440), `_hb_run_kind` … `hm_build_entries` (480), `_vfs_leaf`,
`_vfs_build`, `vec_from_slots` (560), `ss_type_size`, `ss_type_align`, `struct_alloc`, `struct_get_i64` (840),
`struct_put_i64` (880), `tl_value_form` (1520, its 15th `i32.eq` the constant 1145259090), `tl_hold_d_u0`, `tl_hold_d`,
`tally_permanent` (1560), `thw_pscr_head` … `thw_pscr_end_set` (1720), `thw_pscr_frame` … `thw_pscr_peak_set` (1760-7).
Read in the emitted WAT: `_pscr_backstop` is the three guards, the mask, the 'FRGN' then 'PSCR' compares (each load
the K1 `ks_load32`-or-raw block) and `unreachable`; `struct_alloc` is `(param $shape i32) (param $flags i32)` storing
`$flags` at +257; `_hb_lt` lowers `wasm/i64-ctz` to `i64.ctz`.

## 2b. The rig cases on the check run's own kernel (rule 22's fast path)

The one check run stitched a whole kernel WAT, so — the frozen list's build step 2, "each unit-checked by its rig against
a kernel built in a scratch dir" — I assembled it there and ran the kernel-only rig cases on it (`scratchpad/post.sh`,
log `scratchpad/post.log`, 9:14:37–9:14:48 PM ET). No second build; nothing installed; the integrator's
`KERNEL_KEYSTREAM=1` rebuild in a fresh dir stays the one that ships.

```
wat2wasm --enable-threads --enable-exceptions --enable-multi-memory kernel.wat   rc=0 in 1 s
kernel.wasm 394,731 B  sha256 1a625b5a39bc7401c04a0a5868bf938afacd0fbe1a8f432b41ce593686db0f97
exports 937 (installed 66390dd728ff6593: 930); ks_lowered 1 (K1)
gone:    chunked_cons_chunk_off chunked_cons_create chunked_cons_first chunked_cons_more_off chunked_cons_rest
         lazy_chunk_count lazy_chunk_create lazy_chunk_data_create lazy_chunk_data_set lazy_chunk_drop_first
         lazy_chunk_nth_off lazy_kind
new:     hm_build_entries sstruct_seal_pending struct_get_i64 struct_put_i64 thw_pscr_{head,run,top,end,frame,
         regions,peak}{,_set} vec_from_slots
changed: struct_alloc (i32) -> i32  =>  (i32, i32) -> i32          (the only importer: program_runtime.vs:346)

## kernel_direct_pscr_backstop.py                        (U2.0, rigs/k5.log: 2/7 PASS, 1 NOT-YET)
PASS b1 tally_hold (U1_DERIVE clear, tl_hold_d) on a PSCR+FRGN run address traps  [premise True, got trap TrapCode.UNREACHABLE]
PASS b2 tally_hold (U1_DERIVE set, tl_hold_d_u0) on a PSCR+FRGN run address traps  [premise True, got trap TrapCode.UNREACHABLE]
PASS b3 tally_permanent on a PSCR+FRGN run address traps  [premise True, got trap TrapCode.UNREACHABLE]
PASS b4 eve_region_bind on a PSCR+FRGN run address traps  [premise True, got trap TrapCode.UNREACHABLE]
PASS b5 control: an FRGN-only run (no PSCR) keeps answering 0, never traps  [hold-d0=0 perm-d0=0 bind-d0=0 hold-d1=0 perm-d1=0 bind-d1=0]
PASS b6 control: an address past the memory's size answers without a region-base out-of-bounds trap  [... every probe ret 0]
PASS globals_per_instance each mesh instance reads its own ThreadUnsafe_THW_PSCR_* globals  [thw_pscr_head start 0/0, after a write via instance 1: 12345/0]
KERNEL-PSCR-BACKSTOP: 7/7 PASS (0 NOT-YET)                                         exit 0

## kernel_direct_sstruct_tuple.py                        (U2.0, rigs/k6a.log: 1 GREEN, 2 RED, 1 NOT-YET)
RESULT code5_alloc_flags RED shape "a:5" -> count 1, field type 5, field off 8, stride 16 (...); struct_alloc (arity 2) ->
       tag@256=0x1A flags@257=0x81 shape@260=71088(ok); i64 round trip (-1099511627783, -1099511627783);
       missing: a flags operand on sst_alloc_t (params [shape w lay])               <- the port's half only: open item 1
RESULT pending_seal GREEN struct ? B (stride 40); slot image A=d42984caf95a A'=d42984caf95a B=bd0c02d70c62; A==A' True, A==B False;
       A's own SHA @+32 d42984caf95a after the store
RESULT seq_root_kind_tuple GREEN (unchanged: no edit needed)
RESULT seq_root_kind_lineview NOT-YET (K4k left this rebuild)
KERNEL-SSTRUCT-TUPLE: 2 GREEN, 1 RED, 1 NOT-YET                                    exit 1

## kernel_direct_hm_build.py                             (U2.0, rigs/k6b.log: NOT-YET x3)
RESULT build_413 GREEN count 413 (want 413); first unreadable key None
RESULT build_10000 GREEN count 10000 (want 10000); first unreadable key None
RESULT canonical GREEN hm_check_canonical = 0 at 413 and 10,000; the root SHA (+32) equal to the generic chain's at both
                                                                                    exit 0
## kernel_direct_veclin.py from_slots                    (U2.0, rigs/k6b.log: NOT-YET)
RESULT from_slots GREEN 413: count 413, unreadable_from None, vec_check_canonical 0, sha 7aae50fab9259f3e == chain's True;
       10000: count 10000, unreadable_from None, vec_check_canonical 0, sha 41f73a9f7024b762 == chain's True
                                                                                    exit 0
```

**K3 / T10.** `kernel_direct_tally.py`'s world instantiates a program runtime over the kernel, and the port's
`struct_alloc` import (one operand) no longer matches this kernel's (open item 1), so T10 itself cannot run here. Its
substance was probed with kernel exports alone (`scratchpad/probe/k3_probe.py`: the same two frames — one over a 20-entry
`hm_assoc_off` map, one over a frame over a fresh box — built in a kernel scope, kept, tossed, the free trace read;
an unlisted typekey 'RDCX' as the control):

```
scratch kernel:   RDCD: tally_reads(f1, f2, f2 inner) [1, 1, 1]; counts while kept (f1, map, f2, f2 inner, box) [2, 2, 2, 2, 2];
                  the toss freed 90 blocks; freed: {'f1': True, 'map root': True, 'f2': True, 'f2 inner': True, 'box': True}
                  RDCX: tally_reads [0, 0, 0]; the toss freed 59 blocks; freed: {all False}
                  K3-PROBE: PASS
installed kernel: RDCD: tally_reads [0, 0, 0]; the toss freed 59 blocks; freed: {all False}      <- the red before
                  K3-PROBE: FAIL
```

**Regression reads on the touched paths** (the same scratch kernel): `kernel_direct_refused_hold.py` (the hold paths K5
edits; in K1's guard list): `KERNEL-REFUSED-HOLD: 5/5 PASS`. `kernel_direct_veclin.py` default checks (eager slot images
through linear and persistent vector builds, the path K6b adds a test to): see §2c.

## 2c. veclin's default checks, scratch kernel against installed kernel

`kernel_direct_veclin.py` (t0–t5, g0–g8), the same 30 lines on both (`scratchpad/veclin-default.log`):
scratch `KERNEL-VEC-LIN: 24/30 PASS`, installed (66390dd728ff6593) `KERNEL-VEC-LIN: 24/30 PASS`. The six FAILs, on both,
are g7 (×2) and g8 (×4), each reading "0 dirty landings" / "marker 0": the rig probes `VEC_META_OFF` 788 and
`VEC_LIN_OFF` 792, where vec.vs has 404 and 408 (pre-existing, not this lane's; open item 4). Every t and g0–g6 line
PASSes on both — no regression in the eager-image paths K6b touches. (t4, t5 and g4's "root SHA" print 0000000000000000
on both kernels: they read +80, the spec-id field.)

## 3. Untested, and why

- **T10 itself** (`kernel_direct_tally.py t10`): its world links a program runtime over the kernel, which cannot happen
  until the port takes `struct_alloc`'s operand (open item 1). Its content is the K3 probe of §2b, PASS on the scratch
  kernel, FAIL on the installed one.
- **`code5_alloc_flags` GREEN**: its kernel half reads right on the scratch kernel (stride 16, field off 8, arity 2,
  flags@257 = 0x81, the i64 round trip); the remaining RED is `sst_alloc_t`'s params in program_runtime.vs (open item 1).
- **Everything on the integrator's rebuild**: §2b ran on this check run's kernel (`KERNEL_KEYSTREAM=1`, the tree's sources
  plus the other lanes' working-tree edits as of 9:06 PM ET — no kernel source of theirs: their edits are program_runtime.vs
  and core.vs). The shipped kernel is the integrator's fresh-dir rebuild.
- **Cost**: K5's ±2 % hold microbench (the integrator's, median of 3); K6b adds a call and one word load to every eager
  slot image (`_slot_image`) — unmeasured.
- **hm_build_entries' rarer arms**: a repeated key (last value wins, count = distinct keys), a true 128-bit collision
  bucket (needs an xxh3_128 collision), and the `_hb_chain` fallback (n past 41,233 records = one coalescing page's
  989,600-B data region, an allocation failure, or a node past 65,535 B) — no rig case reaches them (the rig's keys are
  distinct, n ≤ 10,000); read, not run.
- **vec_from_slots over deferred slots** (written under the defer flag) and **sealing a struct with REF fields** (the
  `_ser_slot` arm of `_ser_struct`; the rig's structs are all-f64) — read, not run.
- **K5 off the head region**: see open item 7.

## 4. Open items (the blocking one first)

1. **BLOCKING the probe pair — `struct_alloc`'s flags operand changes a kernel export's type.** The port imports
   `(wasm/import kernel/struct_alloc [:i32])` (program_runtime.vs:346) and calls it with one operand in `sst_alloc`
   (:85664) and `sst_alloc_t` (:85994). Until the port imports `[:i32 :i32]` and passes the flags (0 for `rt-struct-alloc`),
   program-runtime does not link or instantiate against the rebuilt kernel — and with it every rig that instantiates a
   program runtime over the kernel: `kernel_direct_tally.py`'s world (T1–T10, the S/G/I cases: K1's guard names T1–T9) and
   spike.py. `code5_alloc_flags` additionally reads `sst_alloc_t`'s params (≥ 4, a flags operand: PLAN.md:223
   "`rt-struct-alloc-t` gains a flags operand"), whose corpus callers are `macros.vs:1982` (the deftype constructor emits
   `rt-struct-alloc-t` with 3 operands) and `core.vs:17316` (the LineRange builder). None of these is in this lane's files,
   and §1b has no row for them. If the lockstep is not wanted in this unit, the alternative is to revert the arity alone
   (`struct_alloc [shape]` writing flags 0), keeping code 5 and the i64 pair: `code5_alloc_flags` then reads RED on its two
   operand lines only.
2. `test/core-census/kernel_v3_hamt.py` reads lazy.vs's globals at import (:61 `LZ = module_globals("lazy.vs")`), so the
   whole script stops at start once lazy.vs is gone; its LAZY row drives the retired `lazy_chunk_data_create` / `_set`;
   its STRUCT row calls `struct_alloc` with one operand (:321). Retire the LAZY row and line 61, pass flags 0 at :321
   (not this lane's file).
3. `spike/atom-domain/spike.py:657` calls `struct_alloc` with one operand (not this lane's file).
4. `kernel_direct_veclin.py`'s other checks t4, t5, g4 compare `ROOT_SHA_OFF` = 80 (`EXTCID_SPEC_ID_OFF`, zero in every
   vector): those comparisons are vacuous today. Left as they are (only `from_slots` was this lane's); its `VEC_META_OFF`
   788 / `VEC_LIN_OFF` 792 also disagree with vec.vs's 404 / 408 (g7, g8).
5. `kernel_direct_sstruct_tuple.py` keeps `seq_root_kind_lineview` NOT-YET (K4k left this rebuild), so the rig exits 1
   even when its other three cases are GREEN; read its RESULT lines.
6. Index stability: lazy.vs's retirement removes 14 functions and 15 globals from the middle of the module, so every
   later function and global index moves (unavoidable with K6f); the new hamt/vec/sstruct/eve forms move later indices
   too. Only K6e's globals were asked to be appended last, and are.
7. K5 catches a scratch address in a run's HEAD region (its base carries FRGN + PSCR, as the rig and PLAN.md §2.A's
   header mark it). An address in a later region of a multi-region run reads that region's tombstone and is not caught;
   PLAN.md's growth claims runs of ≥ 2 regions. If U2.2 / U2.4's runs span regions, the extension is a walk back to the
   head bounded by the run count at +4 (a design change, not made here). A false trap needs a value word inside an
   mm_reserve window's head region whose stale +8 reads 'PSCR' (2^-32 and a misuse besides).
8. A struct written in place after its first image read (`struct_set_mut` on a published struct) is not re-sealed: the
   in-place writers are documented as the builder's, before publication.
9. Behaviour change to name: `kmap.vs tkr` keys a compound key by its image, so a slab struct used as a map key now keys
   by its content digest; before K6b every struct imaged the zero SHA and all struct keys were ONE key (the first
   interned won).
10. `ks.vs:539` and `runtime.vs:4008-4013` comments still name lazy.vs (not this lane's files).
