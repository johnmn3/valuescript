;; retire.vs — the kernel RETIRE: the positional old-vs-new tree diff over the KERNEL block layout, plus the
;; epoch-pinned-reader gate. B5 part (1) of the clear-eve dispatch (P24-26 ledger, 2026-09-02): the twin of
;; `src/vs/eve/retire.js` (collectRetireOffsets, the walker) and the reader-pin half of `src/vs/eve/epoch.js`, over the
;; kernel layout (the own header EXTCID_OWN @0, type-tag @256, payload @257, child slots EXTCID_CORE wide — hamt.vs / vec.vs / list.vs; a set is a flagged map root):
;;
;;   Where the old tree and the new tree differ POSITIONALLY (a child slot whose target block offset is not the same
;;   block), the OLD subtree's nodes are dead; SHARED subtrees (same offset on both sides) are skipped whole — that is
;;   structural sharing, the whole reason the diff is positional rather than a mark-sweep.
;;
;; RULE 12, applied verbatim (CLAUDE.md): nothing is zeroed — `free_block_off` clears a bitmap bit / merges a
;; descriptor, the block bytes stay as they were; no arena, no scratch buffer — the collector writes its offsets into a
;; CALLER-OWNED block and holds no state between calls; memory stays alive exactly while an epoch-pinned reader holds
;; it — the reader ring below is that gate, and `retire_min_safe_epoch` is the ONLY question a deferred free may ask.
;;
;; WHAT RECLAIMS NOW (atom-domain Phase 3 Unit B, 2026-10-20/21; vs/docs/memory-model.md §THE TALLY). An atom's write
;; is reclaimed by THE TALLY (tally.vs): writer-maintained holder counts, deferred release through an epoch-gated zero
;; queue, scopes as atoms with an allocation log. Deleted from this module with that: the reachability scan and its
;; settle, the deferred retirement queue and its descent, the unit birth / roots journals and the unit-end scan, the
;; hold ledger (and its QUEUED mark), the retired list with its descriptor mark and its sweep, and the owned-blob value
;; arm. What stays is the diff the program runtime's last-use frees use (rt-drop-own, rt-supersede, the compiler's
;; table swaps: mode 2, freed at once), its census (mode 1) and its mode 0, which queues a dead block through the tally
;; (tally_retire). A VALUE is never the diff's to release: it lives by its holders' counts and the scopes' logs. A node
;; block the diff meets while a new value or a kept version is named is a CANDIDATE — the new value may hold it as a
;; value or at a moved position — and is kept: nothing here proves an uncounted candidate unreachable (leak over UAF).
;;
;; CLASSIFICATION is by the 16-byte type-CID at +0, never by the tag byte at +256
;; for a block not yet known to be a root: +256 lies outside every block smaller
;; than a collection root (a 32-B box, a 64-B string), in a neighbour.
;;
;; THE READER RING. Header slots (alloc.vs header):
;;   464  RETIRE_EPOCH       i32 — the current epoch (monotone; readers pin it)
;;   468  RETIRE_LAST_SWEPT  i32 — lowest epoch a sweep already found empty
;;   472  RETIRE_RING_BASE   i32 — absolute offset of the readers ring region
;;                                 (a claimed 1 MB region; 0 = not yet claimed)
;; The ring is 262144 i32 reader counters indexed by epoch mod ring size — the
;; same geometry as eve's (constants.js EPOCH_READERS_RING_SIZE), so a
;; JS-side reader of the eve ring and this one agree on what an epoch's count
;; means. Claimed lazily on the first pin; the claim is `claim_region`, the
;; allocator's own primitive (no memory.grow here).
;; THE PIN WINDOW (2026-10-13; the L14 unit-7-round-2 audit's MF2, ledger hand-off (a)). A pin is two steps -- read
;; the epoch e, then ring[e]++ -- and a scan (retire_min_safe_epoch) that ran between them saw no reader at e; every
;; floor writer (retire_set_last_swept: the tally's flush, eve.vs _pt_min_safe on the region free list's gate) then stored a floor
;; past e, and every later scan starts above slot e: the pin was invisible for its whole life, so a block or a region
;; the reader could still see was freed or reused under it (multi-thread only: on one thread nothing runs between the
;; two steps). retire_begin_read now RE-READS the epoch after its increment and re-pins at the new epoch if it moved
;; (the hazard-pointer shape kderef uses for the mark). Why that closes it (the epoch and the ring cells are seq-cst
;; atomics): the pin at e is returned only if the epoch still read e after ring[e]++; so any scan that loads a current
;; epoch > e loads it after the increment, and reads slot e after it too, and the floor it starts from is <= e (by
;; induction: the first floor store > e would come from such a scan, which finds slot e and answers <= e; floors
;; computed from an epoch loaded before the re-read are <= e). The retry runs only when a write advanced the epoch
;; inside the two-instruction window (lock-free: each retry is another thread's completed increment).
;; THE PIN TOKEN (the audit's g<0 nit). The answer is e mod 2^31 (RT_PIN_TOKEN), never negative, so a caller's
;; "g < 0: no pin" (program_runtime.vs's 43 read-row guards, kderef's (>= e 0)) never mistakes a pin for none after
;; 2^31 epochs; retire_end_read / retire_readers index the ring by it (2^18 divides 2^31: the epoch's own slot).
;; THE FAILED RING. -1 means the ring could not be claimed (claim_region at the region ceiling): no slot was taken,
;; so the caller runs unpinned and releases nothing -- which is safe because the failure STOPS THE GATE: the claimer
;; publishes RT_RING_FAILED in RETIRE_RING_BASE_OFF (sticky: no later pin retries the claim) and from then on
;; retire_min_safe_epoch answers the sweep floor as it stands, never the current epoch. Every floor value was some
;; scan's answer, computed from an epoch read before the failure was published, so it is <= the epoch any unpinned
;; reader started at: nothing retired, and no region evicted, after the failure is freed or reused (leak over
;; use-after-free, as the hold ledger's DEGRADED). Before: a failed pin answered -1 and min_safe answered the current
;; epoch with no ring, so every retire was free-able under the reader that could not pin.
;;
;; EXPORTS (all i32 unless noted; offsets are kernel-absolute):
;;   retire_epoch_current []              → epoch
;;   retire_epoch_inc     []              → new epoch (atomic add)
;;   retire_begin_read    []              → a PIN TOKEN (ring[e]++ at the epoch e it re-read after the increment):
;;                                          e mod 2^31, never negative; -1 only when the ring could not be claimed —
;;                                          nothing pinned, and the gate has stopped (THE PIN WINDOW)
;;   retire_end_read      [token]         → 1, 0 if never claimed (an unpaired end_read is a silent no-op)
;;   retire_readers       [token|epoch]   → live reader count for that ring slot
;;   retire_min_safe_epoch []             → the lowest epoch that still has a reader, or the current epoch if none;
;;                                          the floor, frozen, once a ring claim failed
;;   retire_set_last_swept [epoch]        → 1
;;   retire_tree_diff     [old new]       → blocks queued through the tally (mode 0; a candidate is kept)
;;   retire_tree_diff_free [old new]      → blocks FREED at once (mode 2: the compiler's table swaps)
;;   retire_drop_nodes    [v]             → blocks freed: v's own nodes, never its elements (L21's last-use free)
;;   retire_supersede_nodes [old new]     → blocks freed: what old's own structure holds that new's does not
;;   retire_free_stats    [old new stats] → retire_tree_diff_free, plus six i32s at `stats` (the receipt below)
;;   retire_tree_collect  [old new out cap] → the dead block offsets, nothing freed (mode 1): all of them counted, the
;;                                          first `cap` written as i32s at `out`
;;   retire_free_tree     [old]           → blocks freed — the whole old tree (new = 0: nothing shared)
;;   retire_blob_fresh    [v wlo whi]     → 1 unless v is an owned blob handed out before the write window clock value
;;                                          whi:wlo (the swap protocol's statement-swap check)
;;   retire_diff_stats    [old new keep stats] → retire_tree_diff, plus six i32s at `stats`: emitted · refused frees ·
;;                                          candidates kept · 0 · 0 · emitted (the receipt's shape kept)
;;   retire_diff_count    [old new keep stats] → the same walk as a census (mode 1): the six i32s at `stats` are the
;;                                          walk's counts — dead blocks met · 0 · candidates kept · 0 · 0 · dead blocks
;;                                          met — and nothing is queued, freed or tallied (the meter's row)
;;   retire_counters      [out]           → ten i32s at `out` (the observability row's shape kept): six 0s (the deleted
;;                                          retired list's) · ring-slots · 0 · freed-mode2 · refused
;;
;; Every failure is loud: an unknown type tag under a collection slot traps (`wasm/unreachable`) rather than freeing by
;; guess (the F1-T4 discipline).

(ns vs.kernel.wasm.retire {:vs/lang true})

(def body
  '[
     ;; ── header slots (alloc.vs header band 452..511; 456/460 are taken) ──
     (wasm/global RETIRE_EPOCH_OFF       464)
     (wasm/global RETIRE_LAST_SWEPT_OFF  468)
     (wasm/global RETIRE_RING_BASE_OFF   472)
     ;; The retire counters still kept: header cells, rows of the registry header-map.vs (L02) — the numbers are the
     ;; registry's, never chosen here (master plan §2 rule 4); atomic adds, shared across threads. The retired list and
     ;; its counters, the unit counters and journal bases and the deferred queue's cells are deleted with their code
     ;; (atom-domain Phase 3 Unit B; header-map.vs registers them retired).
     (wasm/global RT_CNT_RING_SLOTS_OFF  692)
     (wasm/global RT_CNT_MODE2_OFF       700)
     (wasm/global RT_CNT_REFUSED_OFF     704)
     (wasm/global RETIRE_RING_SIZE       262144)   ;; i32 counters (eve constants.js)
     (wasm/global RETIRE_RING_MASK       262143)
     ;; THE PIN WINDOW (2026-10-13): RETIRE_RING_BASE_OFF holds 0 (not claimed yet), the ring's region (> 0: a region offset
     ;; is >= HEADER_SIZE), or RT_RING_FAILED (the claim failed: sticky; the gate stops, see retire_begin_read).
     (wasm/global RT_RING_FAILED         -1)
     ;; a pin token is the pinned epoch mod 2^31: never negative, and its ring slot (mod 2^18) is the epoch's own
     (wasm/global RT_PIN_TOKEN           2147483647)

     ;; ── kernel block layout (mirrors hamt.vs / vec.vs / set.vs / list.vs) ──
     (wasm/global RT_TAG_OFF             256)   ;; EVE_BLOCK_TYPE_TAG_OFF
     ;; a child slot is EXTCID_CORE (64) bytes, its FLAGS u32 at EXTCID_FLAGS_OFF (extcid.vs; ACTIVE = an occupied slot)
     ;; hamt (T_MAP 0xED) / set (T_SET 0xEE): root child @261; bitmap node
     ;; data_bm @261, node_bm @265, children @269 (cc×64), hashes (dc×16),
     ;; kv region [klen kbytes vlen vbytes]* (map) or [vlen vbytes]* (set).
     (wasm/global RT_ROOT_CHILD_OFF      261)
     (wasm/global RT_NODE_DATA_BM_OFF    261)
     (wasm/global RT_NODE_NODE_BM_OFF    265)
     (wasm/global RT_NODE_CHILDREN_OFF   269)
     (wasm/global RT_HASH_SIZE            16)
     ;; collision node: MAP tag 0x03 (hamt.vs HAMTK_COLL_*: count u8 @257,
     ;; hash @261, entries @293) — SET tag 0x02 (set.vs SETK_COLL_*: count u8
     ;; @257, hash @261, entries @277). The count is ONE BYTE in both
     ;; (i32-store8 at the writers), read with load8-u below.
     (wasm/global RT_COLL_COUNT_OFF      257)
     (wasm/global RT_MAP_COLL_ENTRIES_OFF 293)
     ;; vec (T_VEC 0x12): count @257, shift @261, tail_len @265, tail slot
     ;; @273, trie slot @VEC_TRIE_OFF (vec.vs, 337); node children @265 (32×64).
     (wasm/global RT_VEC_COUNT_OFF       257)
     (wasm/global RT_VEC_SHIFT_OFF       261)
     (wasm/global RT_VEC_TAIL_LEN_OFF    265)
     (wasm/global RT_VEC_TAIL_OFF        273)
     ;; a root's METADATA slot (UP1 A5): read through its owner's name — hamt.vs ROOT_META_OFF, list.vs LIST_META_OFF,
     ;; vec.vs VEC_META_OFF — the collection's metadata map, a VALUE the root holds; what the new value reaches through
     ;; it stays (rt_scan_value)
     ;; L08 K2: the two program-runtime shapes a SORTED root's metadata slot reaches (program_runtime.vs scmp_mk / sx_node,
     ;; written whole by the port, never zeroed): the 16-B comparator box 'scmp' [tag meta cmp idx] (a sorted root's
     ;; metadata slot holds it; children: meta, cmp, idx) and the 20-B index node 'sidx' [tag left right key size]
     ;; (a persistent weight-balanced tree of the stored keys; children: left, right, key; size is a plain int).
     ;; They carry no kernel CID and no tag @+256: they are told by the i32 @+0 alone, and only ever reached through a
     ;; root's metadata slot (or each other), never read at +256.
     (wasm/global RT_SCMP_TAG   1886217075)   ;; 'scmp' 0x706d6373
     (wasm/global RT_SIDX_TAG   2019846515)   ;; 'sidx' 0x78646973
     (wasm/global RT_SB_META_OFF         4)
     (wasm/global RT_SB_CMP_OFF          8)
     (wasm/global RT_SB_IDX_OFF         12)
     (wasm/global RT_SX_LEFT_OFF         4)
     (wasm/global RT_SX_RIGHT_OFF        8)
     (wasm/global RT_SX_KEY_OFF         12)
     (wasm/global RT_SX_BYTES           20)   ;; tag + left + right + key + size
     (wasm/global RT_TK_CLO     1668050720)   ;; 'clo ' (closures.vs TK_CLO): a program closure; capture count @+16
     (wasm/global RT_CLO_CAPC_OFF       16)
     (wasm/global RT_CLO_BYTES          24)   ;; the header a capture-free closure is read through
     ;; L04 round 5 (the deferred retirement queue): the FORM-layout frames a stored value can hold (program_runtime.vs / core.vs: type key @+0, slot
     ;; count @+16, slots @+24+4i — raw slab offsets): a builder's DATA block 'vec ' (1986356000; fill is the count, cap @+20 is zeroed once it is sealed
     ;; into a FORM), a builder HANDLE 'ACCB' (element kind @+12, data block @+24, len @+28), a lazy seq 'LZSQ' (thunk, realized flag, value) and a
     ;; cons cell 'CONS' (first, rest); an atom / volatile cell is told by the i64 @+0 (program_runtime.vs katom / rt-volatile-new)
     ;; A lazy seq's STATE 'LZST' (core.vs lazy-seq* / lazy-force / lazy-run, 1BRC b1 PLANS.md Area 1 Option A): the value its
     ;; carrier's atom holds — slot 0 f or v (its one reference), slot 1 the tag (0 pending · 1 claimed · 2 realized, a raw
     ;; int), slot 2 the claiming thread's id (a raw int). Imaged by identity (eve.vs _slot_image tier 4: no CID, no flat
     ;; kind), so its atom's CAS is an identity CAS. Its head [0x54535A4C][FORM][~tk] matches no _tier2_span CID, no
     ;; _val_kind CID and no _slot_flat_kind key.
     (wasm/global RT_TK_VEC_FORM 1986356000)
     (wasm/global RT_TK_ACCB     1111704385)
     (wasm/global RT_TK_LZSQ     1364417100)
     (wasm/global RT_TK_LZST     1414748748)   ;; 'LZST' 0x54535A4C
     (wasm/global RT_TK_CONS     1397641027)
     (wasm/global RT_FORM_COUNT_OFF 16)
     (wasm/global RT_FORM_SLOTS_OFF 24)
     (wasm/global RT_ACCB_KIND_OFF  12)
     (wasm/global RT_ATOM_CID_LO :- :i64 -2965947086361143594N)   ;; 0xD6D6D6D6D6D6D6D6
     (wasm/global RT_VOL_CID_LO  :- :i64 -2893606913523066921N)   ;; 0xD7D7D7D7D7D7D7D7
     ;; a kernel list's node (list.vs): vlen @+257 (EXTCID_CORE), next slot @+261, the element's slot @LNODE_HEADER_SIZE
     ;; (325); its root's metadata @LIST_META_OFF. The vec root's trie slot is vec.vs VEC_TRIE_OFF, its metadata
     ;; VEC_META_OFF: the positions past a slot are read by their owners' names, so they cannot drift from the writers.
     (wasm/global RT_LNODE_VLEN_OFF      257)
     (wasm/global RT_VEC_NODE_CHILDREN_OFF 265)
     (wasm/global RT_VEC_FANOUT           32)
     ;; list (T_LIST 0x13): head ExtCID @261; node: vlen @257, next ExtCID @261.
     (wasm/global RT_LIST_HEAD_OFF       261)
     (wasm/global RT_LNODE_NEXT_OFF      261)
     ;; type tags (eve.vs / hamt.vs / set.vs / vec.vs / list.vs)
     (wasm/global RT_T_MAP               0xED)
     (wasm/global RT_T_SET               0xEE)
     (wasm/global RT_T_VEC               0x12)
     (wasm/global RT_T_LIST              0x13)
     (wasm/global RT_T_ARRAYMAP          0x16)
     (wasm/global RT_NODE_BITMAP         0x01)     ;; map AND set bitmap nodes
     (wasm/global RT_MAP_NODE_COLLISION  0x03)     ;; T_HAMT_NODE_COLLISION
     (wasm/global RT_SET_NODE_COLLISION  0x02)     ;; SET_NODE_COLLISION

     ;; ── collector sink: mode 0 = queue through the tally; mode 1 = collect into out/cap; mode 2 = free now ──
     ;; Per-call state lives in the CALLER's frame (passed down), never in module globals — the auto-par runtime may run
     ;; collectors on several threads (CLAUDE.md rule 11). `sink` is a record the entry point allocates: a class-4 block
     ;; of manual lifetime, freed on exit (rule 12: an allocation, not a scratch arena).
     (wasm/global RT_SINK_MODE 0)
     (wasm/global RT_SINK_OUT  4)
     (wasm/global RT_SINK_CAP  8)
     (wasm/global RT_SINK_N   12)
     (wasm/global RT_SINK_NCAND    20)   ;; candidates met (rt_cand): kept, never emitted
     (wasm/global RT_SINK_GUARD    24)   ;; 1 = a node block is a candidate too (a new value or a kept version is named)
     (wasm/global RT_SINK_REJECT   40)   ;; frees free_block_off refused (0 in a sound run: its double-free guards)
     (wasm/global RT_SINK_CLASS     4)   ;; 64 B
     (wasm/global RT_DIFF_DEPTH  4096)   ;; a sorted index walk deeper than this stops (the rest stay allocated)
     ;; the kernel collection root CIDs' low words (hamt.vs MAP_ROOT_CID_LO — a knc set is a map root
     ;; flagged @ROOT_FLAGS_OFF —, set.vs SETK_ROOT_CID_LO, vec.vs / list.vs roots), the discriminant f1's own
     ;; readers use ($k7_collrootp); a root also carries its kind's tag @+256
     (wasm/global RT_CID_MAP  -1717986919)   ;; 0x99999999
     (wasm/global RT_CID_SETK  1515870810)   ;; 0x5A5A5A5A
     (wasm/global RT_CID_VEC   1431655765)   ;; 0x55555555
     (wasm/global RT_CID_LIST   286331153)   ;; 0x11111111

     ;; the epoch counters' atomic add (L04 C1-C9 observability): cell is a
     ;; header-cell address (one of RT_CNT_*_OFF). Shared across threads.
     (wasm/defn- rt_cnt_add {:return :none} [cell delta]
       (wasm/drop (wasm/atomic-rmw-add :i32 cell delta)))

     ;; the 1 MB page owning absolute offset off (0 when off is below the slab
     ;; header) -- the same computation free_block_off uses
     (wasm/defn- rt_block_page [off]
       (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (wasm/+ (wasm/global-get HEADER_SIZE)
               (wasm/* (wasm/div-u (wasm/- off (wasm/global-get HEADER_SIZE))
                                   (wasm/global-get REGION_SIZE))
                       (wasm/global-get REGION_SIZE))))

     (wasm/defn- rt_emit {:return :none} [sink off]
       (wasm/let [n :- :i32 (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_N)) :memory data)
               mode :- :i32 (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_MODE)) :memory data)
               discard :- :i32 0
               ix :- :i32 0]
         ;; L14 unit 7: a block of a region this slab's allocator does not own — a page ADOPTED from another slab, one the
         ;; page table EVICTED, a refused or foreign region (alloc.vs region_foreign_p) — is never marked, queued or freed:
         ;; an evicted region is reused for another page once no pinned reader can see it (alloc.vs THE REGION FREE LIST),
         ;; and a mark or a sweep that wrote into it then would write into that page. Refused, as a mark that took nothing
         ;; is (leak over UAF; the page's bytes are its store's, not this slab's). Mode 1 (a census) still counts it.
         (wasm/when (wasm/not= mode 1)
           (wasm/when (region_foreign_p off)
             (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_REJECT))
                          (wasm/+ (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_REJECT)) :memory data) 1)
                          :memory data)
             (wasm/when (wasm/= mode 0) (rt_cnt_add (wasm/global-get RT_CNT_REFUSED_OFF) 1))
             (wasm/return)))
         (wasm/if (wasm/= mode 0)
           ;; the epoch gate, through THE TALLY (tally.vs tally_retire): a dead block no holder counts is queued at zero
           ;; and freed by the tally's flush 2+ epochs behind the oldest pinned reader; one a holder counts is that
           ;; holder's, never the diff's. (The retired list, its descriptor mark and its sweep are deleted — atom-domain
           ;; Phase 3 Unit B.)
           (wasm/when (wasm/= (tally_retire off) 1)
             (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_N)) (wasm/+ n 1) :memory data))
           (wasm/if (wasm/= mode 2)
             ;; VSv1 :free mode: immediate free (CAS-failed allocations never
             ;; visible to readers) -- never queued, never deferred. (L04 C9.)
             ;; THE TALLY'S RULE, mode 0's own, applied here too (2026-10-26, the eval_ir fix): a block a holder counts is
             ;; that holder's, never the diff's — it is left as it is, and the holder's drop and the tally's flush free it.
             ;; MEASURED before (the shipped L24 builder transpiling eval_ir, kernel-rebuild's body 891): the analyzer's
             ;; last-use frees (vs.core/rt-supersede around a loop's `(assoc m …)` / `(conj v …)` recur argument, rt-drop-own
             ;; in statement position — retire_supersede_nodes / retire_drop_nodes, this mode) freed the superseded version's
             ;; root and nodes at once while the loop's CARRY SCOPE still held it (L24 K7, tally_keep_set: count 1, PUB);
             ;; free_block_off's tl_forget erased that count, the freed blocks were handed out again (LIFO) to the lazy
             ;; chain's next realization and published there, and the carry's own drop at the recur then landed on the new
             ;; occupant — a count it never gained — so the toss's flush freed a live block under the walk ("Don't know how
             ;; to create ISeq from: java.lang.Object" / "page … is not resident", alternating with the reuse). With the gate
             ;; the three mode-2 callers free exactly what no holder counts (an unscoped frame's own value, a lost CAS's
             ;; tree, the compiler's table scratch), as before.
             (wasm/do
               (wasm/when (wasm/not= (tally_count off) -1) (wasm/return))
               (wasm/set! ix (rt_leaf_ix off))
               (wasm/set! discard (free_block_off off))
               (wasm/if (wasm/= discard 1)
                 (wasm/do
                   (wasm/when ix (wasm/drop (free_block_off ix)))   ;; the leaf's index table goes with it
                   (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_N)) (wasm/+ n 1) :memory data)
                   (rt_cnt_add (wasm/global-get RT_CNT_MODE2_OFF) 1))
                 (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_REJECT))
                              (wasm/+ (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_REJECT)) :memory data) 1)
                              :memory data)))
             ;; mode 1: collect into out/cap -- nothing freed. EVERY dead block is counted, the first `cap` offsets
             ;; written: a caller that wants the count alone passes out 0, cap 0 (the program row kr.retire_collect
             ;; does), and one whose buffer is short still reads the whole set's size (the pre-L04 rt_emit counted
             ;; unconditionally; the first L04 cut counted only what it wrote, so the count-only call answered 0).
             (wasm/do
               (wasm/when (wasm/<u n (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_CAP)) :memory data))
                 (wasm/i32-store (wasm/+ (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_OUT)) :memory data)
                                   (wasm/shl n 2))
                              off :memory data))
               (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_N)) (wasm/+ n 1) :memory data))))))

     ;; a CANDIDATE — a node block met while a new value or a kept version is named (the new value may hold it as a value,
     ;; or at a moved position: a rebalanced sorted index): the positional diff proves it absent from the new tree's own
     ;; structure only. The reachability scan that settled such a block is deleted (atom-domain Phase 3 Unit B): what a
     ;; holder took is counted by THE TALLY and lives by its count; what no holder counts nothing here can prove
     ;; unreachable, so a candidate is KEPT — counted on the sink, never emitted (rule 12: leak over UAF)
     (wasm/defn- rt_cand {:return :none} [sink off]
       (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_NCAND))
                    (wasm/+ (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_NCAND)) :memory data) 1) :memory data))

     ;; a dead NODE block of the old tree's own structure: released now, or a candidate (kept) when a new value or a kept
     ;; version is named and the mode is not 2
     (wasm/defn- rt_node_out {:return :none} [sink off]
       ;; Mode 2 (the compiler's table swap, the lost-CAS path) frees immediately:
       ;; no reader ever saw the dead set, so no candidate table, whatever the
       ;; guard. (L04 C9 -- makes 5df5fc72d's NF1 real instead of inert.)
       (wasm/if (wasm/= (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_MODE)) :memory data) 2)
         (rt_emit sink off)
         (wasm/if (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_GUARD)) :memory data)
           (rt_cand sink off)
           (rt_emit sink off))))

     ;; slot → target block offset (0 when the slot is empty / inactive)
     ;; L14 C6: through the slot's page CID, never throwing — a page that is not resident here holds nothing of this
     ;; slab's to reclaim (eve_slot_resolve answers -1: read as no target)
     (wasm/defn- rt_slot_off [slot]
       (wasm/let [r :- :i32 0]
         (wasm/when (wasm/= (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_FLAGS_OFF)) :memory data) 0)
           (wasm/return 0))
         (wasm/set! r (eve_slot_resolve slot))
         (wasm/if (wasm/< r 0) 0 r)))

     (wasm/defn- rt_tag [blk]
       (wasm/i32-load8-u (wasm/+ blk (wasm/global-get RT_TAG_OFF)) :memory data))

     (wasm/defn- rt_popcount [x]
       (wasm/let [v :- :i32 x]
         (wasm/set! v (wasm/- v (wasm/bit-and (wasm/shr-u v 1) 0x55555555)))
         (wasm/set! v (wasm/+ (wasm/bit-and v 0x33333333) (wasm/bit-and (wasm/shr-u v 2) 0x33333333)))
         (wasm/set! v (wasm/bit-and (wasm/+ v (wasm/shr-u v 4)) 0x0F0F0F0F))
         (wasm/shr-u (wasm/* v 0x01010101) 24)))

     ;; the linear memory's end, in bytes (memory.size pages x 64 KB; 2^31 at the
     ;; allocator's ceiling reads as a negative i32, so every bound below is unsigned)
     (wasm/defn- rt_mem_end []
       (wasm/shl (wasm/memory-size) 16))

     ;; ── the owned-blob rule: the ONE value kind a retire releases — a
     ;; STRING_LEAF in a class-15 coalescing page. Nothing caches, interns or
     ;; bakes such a block: `string_intern` refuses a leaf past one bitmap class
     ;; (10,216 B), so every literal, keyword and symbol text is smaller; the
     ;; program runtime's box caches hold 32-B boxes; template leaves are data
     ;; segments, not allocator blocks; and the raw multi-region tier past 960 KB
     ;; (f1 $alloc_sized) carries no page header, which the magic test refuses.
     ;; free_block_off's own descriptor lookup (STATUS_ALLOCATED at the block's
     ;; exact data offset) still guards the release itself. ──
     (wasm/defn- rt_owned_blob [blk]
       (wasm/let [page :- :i32 0]
         (wasm/when (wasm/<u blk (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/>u (wasm/+ blk 24) (rt_mem_end)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i64-load blk :memory data) (wasm/global-get STRING_LEAF_CID_LO)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ blk 8) :memory data) (wasm/global-get STRING_LEAF_CID_HI)) (wasm/return 0))
         (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE)
                           (wasm/* (wasm/div-u (wasm/- blk (wasm/global-get HEADER_SIZE)) (wasm/global-get REGION_SIZE))
                                (wasm/global-get REGION_SIZE))))
         (wasm/when (wasm/not= (wasm/i32-load page :memory data) (wasm/global-get PAGE_MAGIC)) (wasm/return 0))
         (wasm/= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS))))

     ;; ── a STRING_LEAF's code-point index table (post-string-nth). program_runtime.vs THE INDEX WORD may publish, in the
     ;; leaf's word @+20, a table block t (t >= 65536, t & 3 = 0; 'cpix' @0, the leaf @4) that nothing but that word
     ;; references: it lives exactly as long as its leaf. rt_leaf_ix reads it while the leaf is still the freeing
     ;; caller's (before the free: after it, the block may be re-handed and its word rewritten by a builder) and
     ;; answers t, or 0 for no table — a word that names no table of this leaf, or a table on no allocator page (a
     ;; claim_region run past ~960 KB carries no page header, as rt_owned_blob's own guard; never released). The
     ;; caller frees t once the leaf's free answered 1: no reader holds t (each read of t holds the leaf, which the
     ;; epoch gate and the hold ledger let go), and the winner of a racing free is the only one that sees 1. ──
     (wasm/defn- rt_leaf_ix [blk]
       (wasm/let [t :- :i32 0
               page :- :i32 0]
         (wasm/when (wasm/<u blk (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/>u (wasm/+ blk 24) (rt_mem_end)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i64-load blk :memory data) (wasm/global-get STRING_LEAF_CID_LO)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ blk 8) :memory data) (wasm/global-get STRING_LEAF_CID_HI)) (wasm/return 0))
         (wasm/when (wasm/bit-and blk 3) (wasm/return 0))
         (wasm/set! t (wasm/atomic-load :i32 (wasm/+ blk 20)))
         (wasm/when (wasm/<u t (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/bit-and t 3) (wasm/return 0))
         (wasm/when (wasm/>u (wasm/+ t 16) (rt_mem_end)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i32-load t :memory data) 2020175971) (wasm/return 0))   ;; 'cpix'
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ t 4) :memory data) blk) (wasm/return 0))
         (wasm/set! page (rt_block_page t))
         (wasm/when (wasm/= page 0) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i32-load page :memory data) (wasm/global-get PAGE_MAGIC)) (wasm/return 0))
         t))

     ;; the kind of a ROOT the walker reads through — its tag (RT_T_MAP / SET /
     ;; VEC / LIST) when the kernel root CID word @+0 AND the matching tag @+256
     ;; both hold (every root block is >= 288 B, so both reads are its own bytes;
     ;; the bound covers the furthest root word the walk reads, the vec root's metadata word @VEC_META_OFF); else 0. A block not
     ;; known to be a root is never read at +256 (a 32-B box's +256 is a neighbour).
     (wasm/defn- rt_root_tag [blk]
       (wasm/let [lo :- :i32 0
               tag :- :i32 0]
         (wasm/when (wasm/<u blk (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/>u (wasm/+ blk (wasm/+ (wasm/global-get VEC_META_OFF) 4)) (rt_mem_end)) (wasm/return 0))
         (wasm/set! lo (wasm/i32-load blk :memory data))
         (wasm/set! tag (rt_tag blk))
         (wasm/when (wasm/= lo (wasm/global-get RT_CID_MAP))
           (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get RT_T_MAP)) (wasm/= tag (wasm/global-get RT_T_SET)))
             (wasm/return tag)))
         (wasm/when (wasm/= lo (wasm/global-get RT_CID_SETK))
           (wasm/when (wasm/= tag (wasm/global-get RT_T_SET)) (wasm/return tag)))
         (wasm/when (wasm/= lo (wasm/global-get RT_CID_VEC))
           (wasm/when (wasm/= tag (wasm/global-get RT_T_VEC)) (wasm/return tag)))
         (wasm/when (wasm/= lo (wasm/global-get RT_CID_LIST))
           (wasm/when (wasm/= tag (wasm/global-get RT_T_LIST)) (wasm/return tag)))
         0))

     ;; ── hamt / set node diff ─────────────────────────────────────────────
     ;; kv region of the old node: (map) [klen kbytes vlen vbytes]*, (set)
     ;; [vlen vbytes]*; every v is a 64-B value slot — a VALUE, never the diff's to release (atom-domain Phase 3
     ;; Unit B: a value lives by THE TALLY's counts and the scopes' logs; the owned-blob value arm is deleted).
     ;; Positional pairing of data entries between old and new is by hash
     ;; (16 B) at the same shift; we free an old entry's value when the new
     ;; node has no entry with the same hash OR its value slot points
     ;; elsewhere. Children pair by bitmap bit.
     (wasm/defn- rt_node_kv_base [node cc dc]
       (wasm/+ node (wasm/+ (wasm/global-get RT_NODE_CHILDREN_OFF)
                      (wasm/+ (wasm/* cc (wasm/global-get EXTCID_CORE))
                           (wasm/* dc (wasm/global-get RT_HASH_SIZE))))))

     ;; child ci of a bitmap node → block offset (0 if inactive)
     (wasm/defn- rt_child_off [node ci]
       (rt_slot_off (wasm/+ node (wasm/+ (wasm/global-get RT_NODE_CHILDREN_OFF)
                                   (wasm/* ci (wasm/global-get EXTCID_CORE))))))

     ;; the NEW node's child for bitmap bit `bit` (0 if no such child)
     (wasm/defn- rt_new_child_for_bit [new_node bit]
       (wasm/when (wasm/= new_node 0) (wasm/return 0))
       (wasm/when (wasm/not= (rt_tag new_node) (wasm/global-get RT_NODE_BITMAP)) (wasm/return 0))
       (wasm/let [nnbm :- :i32 (wasm/i32-load (wasm/+ new_node (wasm/global-get RT_NODE_NODE_BM_OFF)) :memory data)]
         (wasm/when (wasm/= (wasm/bit-and nnbm bit) 0) (wasm/return 0))
         (rt_child_off new_node (rt_popcount (wasm/bit-and nnbm (wasm/- bit 1))))))

     (wasm/defn- rt_bitmap_node_diff {:return :none} [sink old_node new_node is_set]
       (wasm/let [nbm :- :i32 (wasm/i32-load (wasm/+ old_node (wasm/global-get RT_NODE_NODE_BM_OFF)) :memory data)
               cc :- :i32 (rt_popcount nbm)
               bit :- :i32 1
               ci :- :i32 0
               old_child :- :i32 0
               new_child :- :i32 0]
         ;; children, paired by bitmap bit
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/>=u ci cc))
             ;; find the ci-th set bit in nbm
             (wasm/block found
               (wasm/loop scan
                 (wasm/br-if found (wasm/not= (wasm/bit-and nbm bit) 0))
                 (wasm/set! bit (wasm/shl bit 1))
                 (wasm/br scan)))
             (wasm/set! old_child (rt_child_off old_node ci))
             (wasm/set! new_child (rt_new_child_for_bit new_node bit))
             (wasm/when (wasm/not= old_child new_child)
               (rt_node_diff sink old_child new_child is_set))
             (wasm/set! bit (wasm/shl bit 1))
             (wasm/set! ci (wasm/+ ci 1))
             (wasm/br step)))))

     ;; collision node: entries @277 as [klen k vlen v]* (map) / [vlen v]* (set) — values, never the diff's; the node
     ;; itself goes out (rt_node_diff)
     (wasm/defn- rt_coll_tag [is_set]
       (wasm/if is_set (wasm/global-get RT_SET_NODE_COLLISION) (wasm/global-get RT_MAP_NODE_COLLISION)))
     (wasm/defn- rt_coll_count [node]
       (wasm/i32-load8-u (wasm/+ node (wasm/global-get RT_COLL_COUNT_OFF)) :memory data))

     (wasm/defn- rt_node_diff {:return :none} [sink old_node new_node is_set]
       (wasm/when (wasm/= old_node 0) (wasm/return))
       (wasm/when (wasm/= old_node new_node) (wasm/return))     ;; shared subtree
       (wasm/let [tag :- :i32 (rt_tag old_node)]
         (wasm/if (wasm/= tag (wasm/global-get RT_NODE_BITMAP))
           (rt_bitmap_node_diff sink old_node new_node is_set)
           (wasm/when (wasm/not= tag (rt_coll_tag is_set))
             (wasm/unreachable)))
         (rt_node_out sink old_node)))

     ;; ── L08 K2: the sorted shapes ('scmp' box, 'sidx' index node) ─────────────────────────────────────────
     ;; 1 when v is a readable 'scmp' box / 'sidx' node: a block past the header, whole inside the memory, whose i32 @+0
     ;; is the shape's tag (the port's builders write all four / five words of a fresh block; a freed block still holding
     ;; the tag is told apart only by being reached from a live slot, as every shape here is)
     (wasm/defn- rt_is_scmp [v]
       (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (wasm/when (wasm/>u (wasm/+ v 16) (rt_mem_end)) (wasm/return 0))
       (wasm/= (wasm/i32-load v :memory data) (wasm/global-get RT_SCMP_TAG)))

     (wasm/defn- rt_is_sidx [v]
       (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (wasm/when (wasm/>u (wasm/+ v (wasm/global-get RT_SX_BYTES)) (rt_mem_end)) (wasm/return 0))
       (wasm/= (wasm/i32-load v :memory data) (wasm/global-get RT_SIDX_TAG)))

     ;; a dead index node (or box) of the old tree. Mode 2 frees a node the moment the diff meets it, and the index diff
     ;; below pairs old and new nodes by POSITION in a binary tree — a rotation moves a subtree to a position that
     ;; pairs it with another — so while the new tree is non-empty a mode-2 node is a CANDIDATE (rt_settle's scan of the
     ;; new value marks every node it reaches, in any position), never freed unseen. Every other mode goes through
     ;; rt_node_out, which already makes it a candidate whenever a new value or kept version is named.
     (wasm/defn- rt_sidx_out {:return :none} [sink off new_nonempty]
       (wasm/if (wasm/bit-and (wasm/not= new_nonempty 0)
                              (wasm/= (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_MODE)) :memory data) 2))
         (rt_cand sink off)
         (rt_node_out sink off)))

     ;; the positional diff of an old index subtree against the new one at the same position: a shared node (same offset)
     ;; is skipped whole; a node the new tree does not hold at that position is dead — its children are paired with the
     ;; new node's, its KEY is a value (never the diff's), the node itself out. A node the walker cannot read (not a 'sidx',
     ;; or past the memory) is left allocated (leak over UAF). `ne` = the new tree's root (0 = the new tree is empty).
     (wasm/defn- rt_sidx_diff {:return :none} [sink old new depth ne]
       (wasm/let [nl :- :i32 0
               nr :- :i32 0]
         (wasm/when (wasm/= old 0) (wasm/return))
         (wasm/when (wasm/= old new) (wasm/return))                ;; shared subtree
         (wasm/when (wasm/= (rt_is_sidx old) 0) (wasm/return))
         (wasm/when (wasm/>u depth (wasm/global-get RT_DIFF_DEPTH)) (wasm/return))
         (wasm/when (rt_is_sidx new)
           (wasm/set! nl (wasm/i32-load (wasm/+ new (wasm/global-get RT_SX_LEFT_OFF)) :memory data))
           (wasm/set! nr (wasm/i32-load (wasm/+ new (wasm/global-get RT_SX_RIGHT_OFF)) :memory data)))
         (rt_sidx_diff sink (wasm/i32-load (wasm/+ old (wasm/global-get RT_SX_LEFT_OFF)) :memory data) nl (wasm/+ depth 1) ne)
         (rt_sidx_diff sink (wasm/i32-load (wasm/+ old (wasm/global-get RT_SX_RIGHT_OFF)) :memory data) nr (wasm/+ depth 1) ne)
         (rt_sidx_out sink old ne)))

     ;; a map root's metadata slot: the comparator box a sorted root keeps there (anything else in the slot — a metadata
     ;; map, 0 — is a VALUE the root holds, never released here, as before). The old box is dead unless the new root
     ;; holds the same block (then nothing of it changed); its index is diffed against the new box's.
     (wasm/defn- rt_meta_diff {:return :none} [sink old_meta new_meta]
       (wasm/let [ni :- :i32 0]
         (wasm/when (wasm/= old_meta new_meta) (wasm/return))
         (wasm/when (wasm/= (rt_is_scmp old_meta) 0) (wasm/return))
         (wasm/when (rt_is_scmp new_meta)
           (wasm/set! ni (wasm/i32-load (wasm/+ new_meta (wasm/global-get RT_SB_IDX_OFF)) :memory data)))
         (rt_sidx_diff sink (wasm/i32-load (wasm/+ old_meta (wasm/global-get RT_SB_IDX_OFF)) :memory data) ni 0 ni)
         (rt_node_out sink old_meta)))

     (wasm/defn- rt_map_diff {:return :none} [sink old_root new_root is_set]
       (wasm/let [old_child :- :i32 (rt_slot_off (wasm/+ old_root (wasm/global-get RT_ROOT_CHILD_OFF)))
               new_child :- :i32 0
               new_meta :- :i32 0]
         (wasm/when (wasm/not= new_root 0)
           (wasm/when (wasm/= (rt_tag new_root) (rt_tag old_root))
             (wasm/set! new_child (rt_slot_off (wasm/+ new_root (wasm/global-get RT_ROOT_CHILD_OFF))))
             ;; a program map / set root's slot (a set.vs SETK root has none)
             (wasm/when (wasm/= (wasm/i32-load new_root :memory data) (wasm/global-get RT_CID_MAP))
               (wasm/set! new_meta (wasm/i32-load (wasm/+ new_root (wasm/global-get ROOT_META_OFF)) :memory data)))))
         (wasm/when (wasm/not= old_child new_child)
           (rt_node_diff sink old_child new_child is_set))
         (wasm/when (wasm/= (wasm/i32-load old_root :memory data) (wasm/global-get RT_CID_MAP))
           (rt_meta_diff sink (wasm/i32-load (wasm/+ old_root (wasm/global-get ROOT_META_OFF)) :memory data) new_meta))
         (rt_node_out sink old_root)))

     ;; ── vec diff: tail node (values) + trie (interior down to leaves) ────
     ;; `skip`: a block of the new vector that the old trie may hold at another position (the leaf a pop pulls back as the
     ;; new tail) -- never a candidate. A relaxed (RRB) node is not paired positionally (its children are placed by
     ;; cumulative counts, a concat may shift them): it and its subtree are left to their own lineage (leak over UAF).
     (wasm/defn- rt_vec_node_diff {:return :none} [sink old_node new_node shift skip]
       (wasm/when (wasm/= old_node 0) (wasm/return))
       (wasm/when (wasm/= old_node new_node) (wasm/return))
       (wasm/when (wasm/= old_node skip) (wasm/return))
       (wasm/when (wasm/> shift 0)
         (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ old_node 257) :memory data) 1) (wasm/return))
         (wasm/when (wasm/not= new_node 0)
           (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ new_node 257) :memory data) 1) (wasm/return))))
       ;; each node's slots end at its allocation: an exact-size tail leaf
       ;; (vec.vs alloc_vec_leaf) holds fewer than RT_VEC_FANOUT — the
       ;; bytes past it belong to other blocks and are never read as slot
       ;; offsets (eve.vs eve_vec_node_cap)
       (wasm/let [i :- :i32 0
               oc :- :i32 0
               nc :- :i32 0
               ocap :- :i32 (eve_vec_node_cap old_node)
               ncap :- :i32 (wasm/if (wasm/= new_node 0) 0 (eve_vec_node_cap new_node))]
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/>=u i ocap))
             (wasm/set! oc (rt_slot_off (wasm/+ old_node (wasm/+ (wasm/global-get RT_VEC_NODE_CHILDREN_OFF)
                                                        (wasm/* i (wasm/global-get EXTCID_CORE))))))
             (wasm/set! nc (wasm/if (wasm/>=u i ncap) 0
                          (rt_slot_off (wasm/+ new_node (wasm/+ (wasm/global-get RT_VEC_NODE_CHILDREN_OFF)
                                                          (wasm/* i (wasm/global-get EXTCID_CORE)))))))
             (wasm/when (wasm/not= oc nc)
               (wasm/when (wasm/> shift 0)                ;; a leaf slot is a value block: never the diff's
                 (rt_vec_node_diff sink oc nc (wasm/- shift 5) skip)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (rt_node_out sink old_node)))

;; THE VECTOR ARM, positional (L21, 2026-10-17): every pairing is decided from the two roots' own fields, never by
     ;; a scan of the new value. MEASURED before (docs/eve-on-vs/probes/cc2.vs, the walk in mode 2 at each rebind of
     ;; `(conj acc x)`): the arm nominated the old tail and the old trie's right edge on a tail push and left keeping
     ;; them to rt_settle; the scan did not keep the pushed tail, so the leaf the new trie holds was freed and reused --
     ;; 16 of 48 elements read wrong at count 48, a trap at 1,088. Now:
     ;;   * GROWTH or an update in place (the new count >= the old): the new trie's levels above the old height are
     ;;     new (a grown root holds the old trie at child 0), so the old trie is paired with the new one aligned down
     ;;     that child-0 path; a FULL old tail of a vector that grew was pushed into the new trie -- alive, never a
     ;;     candidate -- and any other old tail is paired with the new tail. A new trie LOWER than the old one is not
     ;;     a lineage this arm pairs: the old root only.
     ;;   * A POP (the new count is the old minus one): the old trie aligned down to the new height (a collapsed root
     ;;     keeps child 0; the collapsed nodes are freed), paired with the new trie, the new tail never a candidate
     ;;     (vec_pop Case D pulls the last trie leaf back as the tail); the old tail released as a NODE, its values
     ;;     popped, never nominated.
     ;;   * ANY OTHER SHRINK (a slice, an unrelated smaller vector): the old root only -- a slice may share leaves at
     ;;     shifted positions, which a positional pairing cannot see (leak over UAF, named).
     (wasm/defn- rt_vec_diff {:return :none} [sink old_root new_root]
       (wasm/let [same_kind :- :i32 (wasm/if (wasm/= new_root 0) 0 (wasm/= (rt_tag new_root) (wasm/global-get RT_T_VEC)))
               o_tail :- :i32 (rt_slot_off (wasm/+ old_root (wasm/global-get RT_VEC_TAIL_OFF)))
               o_trie :- :i32 (rt_slot_off (wasm/+ old_root (wasm/global-get VEC_TRIE_OFF)))
               o_cnt :- :i32 (wasm/i32-load (wasm/+ old_root (wasm/global-get RT_VEC_COUNT_OFF)) :memory data)
               o_tl :- :i32 (wasm/i32-load (wasm/+ old_root (wasm/global-get RT_VEC_TAIL_LEN_OFF)) :memory data)
               n_tail :- :i32 0
               n_trie :- :i32 0
               n_cnt :- :i32 0
               n_shift :- :i32 0
               ot :- :i32 0
               nt :- :i32 0
               s :- :i32 0
               c :- :i32 0
               shift :- :i32 (wasm/i32-load (wasm/+ old_root (wasm/global-get RT_VEC_SHIFT_OFF)) :memory data)]
         (wasm/when same_kind
           (wasm/set! n_tail (rt_slot_off (wasm/+ new_root (wasm/global-get RT_VEC_TAIL_OFF))))
           (wasm/set! n_trie (rt_slot_off (wasm/+ new_root (wasm/global-get VEC_TRIE_OFF))))
           (wasm/set! n_cnt (wasm/i32-load (wasm/+ new_root (wasm/global-get RT_VEC_COUNT_OFF)) :memory data))
           (wasm/set! n_shift (wasm/i32-load (wasm/+ new_root (wasm/global-get RT_VEC_SHIFT_OFF)) :memory data))
           ;; An EMPTY new vector holds no node at all (vec_create, vec_pop of one, an empty vec_slice / vec_persistent
           ;; zero its tail and trie slots), so the walk below releases the old tail and trie whole, as for a nil new
           ;; value (measured: `(reset! a [])` kept a 60-element vector's tail leaf and trie leaf, 2 x 10,240 B a round).
           (wasm/when (wasm/not= n_cnt 0)
             (wasm/when (wasm/>=u n_cnt o_cnt)
               (wasm/when (wasm/<u n_shift shift)
                 (rt_node_out sink old_root)
                 (wasm/return))
               (wasm/set! nt n_trie)
               (wasm/set! s n_shift)
               (wasm/block a
                 (wasm/loop al
                   (wasm/br-if a (wasm/<=u s shift))
                   (wasm/br-if a (wasm/= nt 0))
                   (wasm/set! nt (rt_slot_off (wasm/+ nt (wasm/global-get RT_VEC_NODE_CHILDREN_OFF))))
                   (wasm/set! s (wasm/- s 5))
                   (wasm/br al)))
               (wasm/when (wasm/not= o_tail n_tail)
                 (wasm/when (wasm/zero? (wasm/bit-and (wasm/>u n_cnt o_cnt) (wasm/>=u o_tl 32)))
                   (rt_vec_node_diff sink o_tail n_tail 0 n_tail)))
               (wasm/when (wasm/not= o_trie nt)
                 (rt_vec_node_diff sink o_trie nt shift n_tail))
               (rt_node_out sink old_root)
               (wasm/return))
             (wasm/when (wasm/= n_cnt (wasm/- o_cnt 1))
               ;; the old trie aligned down to the new height: each collapsed level's node is the old root's own
               (wasm/set! ot o_trie)
               (wasm/set! s shift)
               (wasm/block b
                 (wasm/loop bl
                   (wasm/br-if b (wasm/<=u s n_shift))
                   (wasm/br-if b (wasm/= ot 0))
                   (wasm/br-if b (wasm/bit-and (wasm/i32-load (wasm/+ ot 257) :memory data) 1))
                   (wasm/set! c (rt_slot_off (wasm/+ ot (wasm/global-get RT_VEC_NODE_CHILDREN_OFF))))
                   (wasm/when (wasm/not= ot n_tail) (rt_node_out sink ot))
                   (wasm/set! ot c)
                   (wasm/set! s (wasm/- s 5))
                   (wasm/br bl)))
               (wasm/when (wasm/= s n_shift)
                 ;; the old tail's values are POPPED values (the last slot; every slot when Case D pulls a trie leaf back
                 ;; as the new tail), never a replaced one: the node only [V6], a popped blob a leak, never a release.
                 ;; MEASURED (EM0, L21's gen-2 7d6eb0a5): pairing the tails' slots released a popped blob a local still
                 ;; held — retire_parity_base_test `a blob popped off`, [3 0 3 0 0 3] where the twin read [2 0 2 0 0 2]
                 (wasm/when (wasm/not= o_tail n_tail)
                   (rt_node_out sink o_tail))
                 (wasm/when (wasm/not= ot n_trie)
                   (rt_vec_node_diff sink ot n_trie s n_tail)))
               (rt_node_out sink old_root)
               (wasm/return))
             (rt_node_out sink old_root)
             (wasm/return)))
         ;; not a vector, or empty: the tail is a LEAF node (values); the trie root is `shift` levels above its leaves
         ;; (vec.vs vec_nth: "leaf reached when shift hits zero"), released whole
         (wasm/when (wasm/not= o_tail n_tail)
           (rt_vec_node_diff sink o_tail n_tail 0 0))
         (wasm/when (wasm/not= o_trie n_trie)
           (rt_vec_node_diff sink o_trie n_trie shift 0))
         (rt_node_out sink old_root)))

     ;; ── list diff: walk old nodes until the new list's head is reached
     ;; (a conj'd list shares its tail structurally: old head == some new
     ;; node's next) ────────────────────────────────────────────────────
     (wasm/defn- rt_list_diff {:return :none} [sink old_root new_root]
       (wasm/let [node :- :i32 (rt_slot_off (wasm/+ old_root (wasm/global-get RT_LIST_HEAD_OFF)))
               n_head :- :i32 0
               nxt :- :i32 0
               probe :- :i32 0
               shared :- :i32 0]
         (wasm/when (wasm/not= new_root 0)
           (wasm/when (wasm/= (rt_tag new_root) (wasm/global-get RT_T_LIST))
             (wasm/set! n_head (rt_slot_off (wasm/+ new_root (wasm/global-get RT_LIST_HEAD_OFF))))))
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/= node 0))
             ;; is `node` reachable from the new head? (the new list is a
             ;; prefix-extension or a suffix of the old one: linear probe)
             (wasm/set! shared 0)
             (wasm/set! probe n_head)
             (wasm/block pd
               (wasm/loop pstep
                 (wasm/br-if pd (wasm/= probe 0))
                 (wasm/when (wasm/= probe node) (wasm/set! shared 1) (wasm/br pd))
                 (wasm/set! probe (rt_slot_off (wasm/+ probe (wasm/global-get RT_LNODE_NEXT_OFF))))
                 (wasm/br pstep)))
             (wasm/br-if d shared)
             (wasm/set! nxt (rt_slot_off (wasm/+ node (wasm/global-get RT_LNODE_NEXT_OFF))))
             (rt_node_out sink node)
             (wasm/set! node nxt)
             (wasm/br step)))
         (rt_node_out sink old_root)))

     ;; ── the dispatcher: old collection root vs new root ──────────────────
     ;; Both sides are screened by rt_root_tag (the CID word, then the tag): the
     ;; new side pairs positionally only when it is a root of the SAME kind (else
     ;; nothing of the old structure is shared with it). An old value that is not
     ;; a collection root — a scalar, a string, a keyword, an RB / array-map root,
     ;; a program-runtime block — goes to the value arm (the owned-blob rule), never
     ;; "dead as a whole": the kernel shares scalars (VALUE OWNERSHIP above).
     (wasm/defn- rt_diff {:return :none} [sink old_root new_root]
       (wasm/let [tag :- :i32 0
               nr :- :i32 new_root]
         (wasm/when (wasm/= old_root 0) (wasm/return))
         (wasm/when (wasm/= old_root new_root) (wasm/return))
         (wasm/set! tag (rt_root_tag old_root))
         (wasm/when (wasm/= tag 0) (wasm/return))   ;; no collection root: a value, never the diff's
         (wasm/when (wasm/not= (rt_root_tag new_root) tag) (wasm/set! nr 0))
         (wasm/if (wasm/= tag (wasm/global-get RT_T_MAP))
           (rt_map_diff sink old_root nr 0)
           (wasm/if (wasm/= tag (wasm/global-get RT_T_SET))
             (rt_map_diff sink old_root nr 1)
             (wasm/if (wasm/= tag (wasm/global-get RT_T_VEC))
               (rt_vec_diff sink old_root nr)
               (rt_list_diff sink old_root nr))))))

     ;; ── the kernel's readers of a value's kind, kept from the reachability scan (deleted, atom-domain Phase 3 Unit B:
     ;; the tally's counts answer the question it approximated); tally.vs reads both ──
     ;; a reference-free kernel scalar (its full CID word @+0): a string leaf (every
     ;; keyword and symbol text on the program leg is one), a keyword block (the
     ;; pre-A1 KEYWORD_CID kind and the UP1 A1 'kwlf' class), an INT32
     ;; / FLOAT64 box, a BOOL, a NIL block
     (wasm/defn- rt_leaf_scalar [v]
       (wasm/let [c :- :i64 (wasm/i64-load v :memory data)]
         (wasm/bit-or
           (wasm/bit-or (wasm/bit-or (wasm/= c (wasm/global-get STRING_LEAF_CID_LO))
                               (wasm/bit-or (wasm/= c (wasm/global-get KEYWORD_CID_LO))
                                         (wasm/= c (wasm/global-get KEYWORD_KWLF_CID_LO))))
                     (wasm/bit-or (wasm/= c (wasm/global-get INT32_TYPE_CID_LO))
                               (wasm/= c (wasm/global-get EVE_FLOAT64_CID_LO))))
           (wasm/bit-or (wasm/bit-or (wasm/= c (wasm/global-get BOOL_TRUE_CID_LO))
                               (wasm/= c (wasm/global-get BOOL_FALSE_CID_LO)))
                     (wasm/= c (wasm/global-get NIL_VALUE_CID_LO))))))

     ;; the slot count of a readable FORM-layout frame of type key tk (program_runtime.vs / core.vs: type key @+0, count @+16, slots @+24+4i), else -1:
     ;; 4-aligned, past the header, whole inside the memory with its n slots. A 'vec ' data block's count is its FILL (its cap @+20 is zeroed once sealed).
     (wasm/defn- rt_form_n [v tk]
       (wasm/let [n :- :i32 0]
         (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE)) (wasm/return -1))
         (wasm/when (wasm/not= (wasm/bit-and v 3) 0) (wasm/return -1))
         (wasm/when (wasm/>u (wasm/+ v (wasm/global-get RT_FORM_SLOTS_OFF)) (rt_mem_end)) (wasm/return -1))
         (wasm/when (wasm/not= (wasm/i32-load v :memory data) tk) (wasm/return -1))
         (wasm/set! n (wasm/i32-load (wasm/+ v (wasm/global-get RT_FORM_COUNT_OFF)) :memory data))
         (wasm/when (wasm/>u n 65535) (wasm/return -1))
         (wasm/when (wasm/>u (wasm/+ v (wasm/+ (wasm/global-get RT_FORM_SLOTS_OFF) (wasm/shl n 2))) (rt_mem_end)) (wasm/return -1))
         n))

     ;; ── entry points ─────────────────────────────────────────────────────
     ;; one retire: the positional diff of old against new. A dead node block is emitted as the walk meets it (mode 2
     ;; frees it, mode 0 queues it through the tally, mode 1 collects it), or — mode 0 / 1 with a new value or a KEPT
     ;; version named (`keep`, a block past the header) — kept as a candidate (rt_cand). The sink is freed on exit.
     ;; Answers the blocks emitted. With a non-zero `stats` it also writes six i32s there, the receipt's shape kept:
     ;; emitted · refused frees · candidates kept · 0 · 0 · emitted (the zeros were the deleted scan's inconclusive and
     ;; table-overflow fields). The manual hold is up for the whole run: the sink is manual-lifetime machinery, never a
     ;; scope's value.
     (wasm/defn- rt_run [old_root new_root mode out cap stats keep]
       (wasm/global-set rt_manual_hold (wasm/+ (wasm/global-get rt_manual_hold) 1))
       (wasm/let [r :- :i32 (rt_run_body old_root new_root mode out cap stats keep)]
         (wasm/global-set rt_manual_hold (wasm/- (wasm/global-get rt_manual_hold) 1))
         r))

     (wasm/defn- rt_run_body [old_root new_root mode out cap stats keep]
       (wasm/let [sink :- :i32 0
               guard :- :i32 (wasm/bit-or (wasm/>=u new_root (wasm/global-get HEADER_SIZE))
                                          (wasm/>=u keep (wasm/global-get HEADER_SIZE)))
               n :- :i32 0
               discard :- :i32 0]
         (wasm/set! sink (rt_alloc_manual (wasm/global-get RT_SINK_CLASS)))
         (wasm/when (wasm/< sink 0) (wasm/return -1))
         (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_MODE)) mode :memory data)
         (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_OUT)) out :memory data)
         (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_CAP)) cap :memory data)
         (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_N)) 0 :memory data)
         (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_NCAND)) 0 :memory data)
         (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_GUARD)) guard :memory data)
         (wasm/i32-store (wasm/+ sink (wasm/global-get RT_SINK_REJECT)) 0 :memory data)
         (rt_diff sink old_root new_root)
         (wasm/set! n (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_N)) :memory data))
         (wasm/when (wasm/not= stats 0)
           (wasm/i32-store stats n :memory data)
           (wasm/i32-store (wasm/+ stats 4) (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_REJECT)) :memory data) :memory data)
           (wasm/i32-store (wasm/+ stats 8) (wasm/i32-load (wasm/+ sink (wasm/global-get RT_SINK_NCAND)) :memory data) :memory data)
           (wasm/i32-store (wasm/+ stats 12) 0 :memory data)
           (wasm/i32-store (wasm/+ stats 16) 0 :memory data)
           (wasm/i32-store (wasm/+ stats 20) n :memory data))
         (wasm/set! discard (free_block_off sink))
         n))

     ;; the "free" variant: VSv1 :free mode (mode 2 -- immediate free). The
     ;; compiler's defs/ns tables (compile.vs, the only callers) retire
     ;; compilation scratch no reader ever saw, so no epoch gate applies --
     ;; the call sites' own comments already say "VSv1 :free mode".
     (wasm/defn retire_tree_diff_free {:export true} [old_root new_root]
       (rt_run old_root new_root 2 0 0 0 0))

     ;; retire_drop_nodes [v] -> blocks freed (L21, the operator's ruling (B) of 2026-10-17: a last-use free of a value
     ;; the frame made). The walk in mode 2 against nothing -- every node of v's OWN structure (a vector's root, tail
     ;; and trie, a map's or a set's root and nodes, a list's cells) freed at once, as the lost CAS's tree is (model 5):
     ;; the caller proved v was built by this frame (a collection literal, or the result of a fn whose every return is
     ;; one) and never handed out (each use a read). The ELEMENTS are not the frame's -- a literal holds what it was
     ;; given -- and a value is never the diff's (the value arm is deleted), and a nested collection value is never recursed
     ;; into (VALUE OWNERSHIP above). A map's canonical key blocks are the map's own and stay allocated (named: a leak,
     ;; never a use-after-free). A raw scalar or nil (below the header) frees nothing.
     (wasm/defn retire_drop_nodes {:export true} [v]
       (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (rt_run v 0 2 0 0 0 0))

     ;; retire_supersede_nodes [old new] -> blocks freed (L21, ruling (B)): a frame's own value rebound to its
     ;; persistent update -- `(recur … (assoc m k v) …)` over a lineage the frame built -- reclaims what old held that
     ;; new does not, by the walk in mode 2 (old was never handed out: nothing but this frame read it), with the value
     ;; arm off as retire_drop_nodes: a replaced value is not the frame's to free.
     (wasm/defn retire_supersede_nodes {:export true} [old new]
       (wasm/when (wasm/<u old (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (wasm/when (wasm/= old new) (wasm/return 0))
       (rt_run old new 2 0 0 0 0))

     ;; mode 0: the dead blocks queued through the tally (rt_emit)
     (wasm/defn retire_tree_diff {:export true} [old_root new_root]
       (rt_run old_root new_root 0 0 0 0 0))

     (wasm/defn retire_tree_collect {:export true} [old_root new_root out cap]
       ;; mode 1 names the retire set: a candidate is kept, as mode 0 keeps it (L04 C13)
       (rt_run old_root new_root 1 out cap 0 0))

     (wasm/defn retire_free_tree {:export true} [old_root]
       ;; Mode 2 = immediate free (VSv1 :free mode for CAS-failed allocations
       ;; that were never visible to readers)
       (rt_run old_root 0 2 0 0 0 0))

     ;; Mode 2 with the six-i32 receipt (L04 C9): the positional dead set freed
     ;; immediately, under any pin, never touching the retired list.
     (wasm/defn retire_free_stats {:export true} [old_root new_root stats]
       (rt_run old_root new_root 2 0 0 stats 0))

     ;; a big string the swap protocol is about to write (core.vs prog-h-state-own?): 1 unless it is an
     ;; owned blob — the one value kind a retire releases — handed out before the write window clock value
     ;; whi:wlo, i.e. made before the swap's window opened and so possibly held elsewhere
     (wasm/defn retire_blob_fresh {:export true} [v wlo whi]
       (wasm/when (wasm/= (rt_owned_blob v) 0) (wasm/return 1))
       (alloc_c15_birth_ge v wlo whi))

     ;; mode 0 with its receipt: the counts rt_run writes at `stats` (a caller-owned 24-B block); a non-zero keep (a block
     ;; past the header) makes every node a candidate, as a new value does
     (wasm/defn retire_diff_stats {:export true} [old_root new_root keep stats]
       (rt_run old_root new_root 0 0 0 stats keep))

     ;; mode 1 with its receipt: the census of the same walk — what a retire of old against new would meet,
     ;; counted only: nothing is queued through the tally, freed, or tallied back (MD-3 F5: retire_diff_stats
     ;; retires, so a reading taken for counts alone must not call it). The receipt's fields are the walk's
     ;; own counts: dead blocks met · 0 (a census refuses no free) · candidates kept · 0 · 0 · dead blocks met.
     (wasm/defn retire_diff_count {:export true} [old_root new_root keep stats]
       (rt_run old_root new_root 1 0 0 stats keep))

     ;; ── MANUAL-LIFETIME allocations: a block the kernel frees by hand (free_block_off) — the diff's sink, eve.vs's
     ;; scratch blocks and hold chunks, typedef blocks, the page-fault marker, the introspection dump. No allocation log
     ;; notes it while the hold is up (tally.vs tl_log_note): a scope's toss must never free a block its owner frees by
     ;; hand. (The unit journals, their frames and the unit-end scan are deleted — atom-domain Phase 3 Unit B: a unit is a
     ;; scope of the tally, program_runtime.vs pm_unit_begin / pm_unit_end.) Per instance, so per thread (rule 11). ──
     (wasm/global rt_manual_hold {:mut :i32} 0)

     (wasm/defn- rt_alloc_manual [class_idx]
       (wasm/global-set rt_manual_hold (wasm/+ (wasm/global-get rt_manual_hold) 1))
       (wasm/let [r :- :i32 (alloc_block class_idx)]
         (wasm/global-set rt_manual_hold (wasm/- (wasm/global-get rt_manual_hold) 1))
         r))

     ;; ── the epoch-pinned-reader gate ─────────────────────────────────────
     (wasm/defn retire_epoch_current {:export true} []
       (wasm/atomic-load :i32 (wasm/global-get RETIRE_EPOCH_OFF)))

     (wasm/defn retire_epoch_inc {:export true} []
       (wasm/+ (wasm/atomic-rmw-add :i32 (wasm/global-get RETIRE_EPOCH_OFF) 1) 1))

     (wasm/defn- rt_ring_base []
       (wasm/let [base :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_RING_BASE_OFF))
               prev :- :i32 0]
         (wasm/when (wasm/> base 0) (wasm/return base))
         ;; THE FAILED RING is sticky: no later pin retries the claim
         (wasm/when (wasm/= base (wasm/global-get RT_RING_FAILED)) (wasm/return -1))
         (wasm/set! base (claim_region))
         (wasm/when (wasm/< base 0)
           ;; publish the failure (the gate stops); a racing claimer that published a ring first wins
           (wasm/set! prev (wasm/atomic-rmw-cas :i32 (wasm/global-get RETIRE_RING_BASE_OFF) 0 (wasm/global-get RT_RING_FAILED)))
           (wasm/return (wasm/if (wasm/> prev 0) prev -1)))
         ;; publish once; a racing claimer keeps the first and drops its own
         ;; region's claim (a claimed region is never returned — the loser's
         ;; region stays claimed and idle; claim_region has no un-claim, and
         ;; this path runs once per slab lifetime in practice). A failure
         ;; published meanwhile stands (the gate has stopped): no pin then.
         (wasm/set! prev (wasm/atomic-rmw-cas :i32 (wasm/global-get RETIRE_RING_BASE_OFF) 0 base))
         (wasm/when (wasm/= prev 0) (wasm/return base))
         (wasm/if (wasm/> prev 0) prev -1)))

     (wasm/defn- rt_ring_slot [base epoch]
       (wasm/+ base (wasm/shl (wasm/bit-and epoch (wasm/global-get RETIRE_RING_MASK)) 2)))

     ;; S-2: an unpaired end_read never drives a ring slot negative (a
     ;; double unpin made the next reader at that slot invisible to
     ;; retire_min_safe_epoch, which only treats slots > 0 as pinned). The CAS
     ;; loop decrements only when the count is positive; otherwise the unpin is
     ;; a silent no-op.
     (wasm/defn- rt_ring_dec {:return :none} [slot]
       (wasm/let [n :- :i32 0]
         (wasm/block done
           (wasm/loop again
             (wasm/set! n (wasm/atomic-load :i32 slot))
             ;; nothing pinned here: no-op, never -1
             (wasm/br-if done (wasm/<= n 0))
             ;; decremented iff the slot still holds what we saw
             (wasm/br-if done (wasm/= (wasm/atomic-rmw-cas :i32 slot n (wasm/- n 1)) n))
             (wasm/br again)))))

     ;; ── THIS THREAD'S OPEN PINS (the session's trip recovery, item 3 of the eve compile wall, 2026-11-24). A TRIP skips
     ;; every finally (core.vs prog-h-state-pinned-apply: "rt-try0 lets a trip go on"), so a trip crossing a pinned region
     ;; — a swap! fn calling a member with no row — leaves its ring slot counted for ever. A run ends at its trip; THE
     ;; SESSION (and the REPL, REPL-DECISIONS ruling 8) goes on, and from then retire_min_safe_epoch answers the leaked
     ;; epoch: no flush frees anything, the zero queue grows past TALLY_ZQ_CAP / 2, and every materialized toss then walks
     ;; the whole queue (tl_toss_flush_due's pressure arm). MEASURED (probe image 68fdc768, loader-flavor eve bundle,
     ;; `session lazy macros`): after eve's install (395 tripped statements) min-safe 85,073 vs current 101,825, queue
     ;; 87,518; `(ns …)` 17 s, a one-line def 71 s, a two-line defmacro 181 s — against 0.01 / 0.11 / 0.22 s with no
     ;; install. A plain session reproduces it with one trip: `(swap! a (fn [x] (g x)))`, g declared and unbound.
     ;; So each thread notes the epochs it pins (a pin is the protocol's alone: begun and ended on its thread) and the
     ;; session releases what a request left (retire_thread_unpin_all, boot.vs at a request's end, beside ses_unbind).
     ;; Rule 12's per-thread scratch: the block is named by a ThreadUnsafe global only, holds epochs (no value), its two
     ;; words are written at its making and entries [0, count) before they are read; it is manual-lifetime (rt_alloc_manual:
     ;; no log notes it), the thread's own, freed by retire_thread_unpin_all's thread-end call (tally_thread_release).
     ;; @0 count · @4 capacity · @8 the epochs. It grows by class (288 B → … → 10,240 B, 2,558 epochs): eve's install left
     ;; 385 pins in ONE request (MEASURED, above). A pin past the largest is counted in ThreadUnsafe_RT_PINS_LOST only.
     (wasm/global ThreadUnsafe_RT_PINS_BLK  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_RT_PINS_LOST {:mut :i32} 0)
     (wasm/global RT_PINS_BYTES0 288)
     (wasm/defn- rt_pin_block [bytes]
       (wasm/let [c :- :i32 (size_to_class bytes)
               b :- :i32 0]
         (wasm/when (wasm/< c 0) (wasm/return 0))
         (wasm/set! b (rt_alloc_manual c))
         (wasm/when (wasm/> b 0)
           (wasm/i32-store b 0 :memory data)
           (wasm/i32-store (wasm/+ b 4) (wasm/shr-u (wasm/- (class_to_block_size c) 8) 2) :memory data))
         b))
     (wasm/defn- rt_pin_lost {:return :none} []
       (wasm/global-set ThreadUnsafe_RT_PINS_LOST (wasm/+ (wasm/global-get ThreadUnsafe_RT_PINS_LOST) 1)))
     (wasm/defn- rt_pin_note {:return :none} [tok]
       (wasm/let [b :- :i32 (wasm/global-get ThreadUnsafe_RT_PINS_BLK)
               n :- :i32 0
               cap :- :i32 0
               nb :- :i32 0]
         (wasm/when (wasm/zero? b)
           (wasm/set! b (rt_pin_block (wasm/global-get RT_PINS_BYTES0)))
           (wasm/when (wasm/<= b 0) (rt_pin_lost) (wasm/return))
           (wasm/global-set ThreadUnsafe_RT_PINS_BLK b))
         (wasm/set! n (wasm/i32-load b :memory data))
         (wasm/set! cap (wasm/i32-load (wasm/+ b 4) :memory data))
         (wasm/when (wasm/>=u n cap)
           ;; full: the next class up takes the entries (its two words written at its making, [0, n) copied before any
           ;; read), the old block freed
           (wasm/set! nb (rt_pin_block (wasm/shl (wasm/+ (wasm/shl cap 2) 8) 1)))
           (wasm/when (wasm/<= nb 0) (rt_pin_lost) (wasm/return))
           (wasm/memory-copy (wasm/+ nb 8) (wasm/+ b 8) (wasm/shl n 2) :memory data)
           (wasm/i32-store nb n :memory data)
           (wasm/drop (free_block_off b))
           (wasm/set! b nb)
           (wasm/global-set ThreadUnsafe_RT_PINS_BLK b))
         (wasm/i32-store (wasm/+ b (wasm/+ 8 (wasm/shl n 2))) tok :memory data)
         (wasm/i32-store b (wasm/+ n 1) :memory data)))
     ;; the newest matching entry goes (the common case is the top: pins nest); the last entry takes its place. A token
     ;; this thread never noted (a stray end, S-2; a pin past the cap) changes nothing here
     (wasm/defn- rt_pin_forget {:return :none} [tok]
       (wasm/let [b :- :i32 (wasm/global-get ThreadUnsafe_RT_PINS_BLK)
               n :- :i32 0
               i :- :i32 0]
         (wasm/when (wasm/zero? b) (wasm/return))
         (wasm/set! n (wasm/i32-load b :memory data))
         (wasm/set! i n)
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/zero? i))
             (wasm/set! i (wasm/- i 1))
             (wasm/when (wasm/= (wasm/i32-load (wasm/+ b (wasm/+ 8 (wasm/shl i 2))) :memory data) tok)
               (wasm/set! n (wasm/- n 1))
               (wasm/i32-store (wasm/+ b (wasm/+ 8 (wasm/shl i 2)))
                               (wasm/i32-load (wasm/+ b (wasm/+ 8 (wasm/shl n 2))) :memory data) :memory data)
               (wasm/i32-store b n :memory data)
               (wasm/return))
             (wasm/br l)))))
     ;; every pin this thread still holds released (its ring slot decremented, once per note) — the caller holds none it
     ;; will end (THE SESSION at a request's end: the request's protocol regions are over, so what is open was left by a
     ;; trip). drop_blk 1 also throws the block away (the thread's end). Answers the pins released; the untracked ones past
     ;; the largest block are reported in the high half (count << 16) and their count reset — they stay pinned
     (wasm/defn retire_thread_unpin_all {:export true} [drop_blk]
       (wasm/let [base :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_RING_BASE_OFF))
               b :- :i32 (wasm/global-get ThreadUnsafe_RT_PINS_BLK)
               n :- :i32 0
               i :- :i32 0
               lost :- :i32 (wasm/global-get ThreadUnsafe_RT_PINS_LOST)]
         (wasm/global-set ThreadUnsafe_RT_PINS_LOST 0)
         (wasm/when (wasm/zero? b) (wasm/return (wasm/shl lost 16)))
         (wasm/set! n (wasm/i32-load b :memory data))
         (wasm/when (wasm/> base 0)
           (wasm/block d
             (wasm/loop l
               (wasm/br-if d (wasm/>=u i n))
               (rt_ring_dec (rt_ring_slot base (wasm/i32-load (wasm/+ b (wasm/+ 8 (wasm/shl i 2))) :memory data)))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br l))))
         (wasm/i32-store b 0 :memory data)
         (wasm/when drop_blk
           (wasm/drop (free_block_off b))
           (wasm/global-set ThreadUnsafe_RT_PINS_BLK 0))
         (wasm/bit-or n (wasm/shl lost 16))))

     ;; THE PIN WINDOW (header): pin at e, re-read the epoch, re-pin at the new epoch until it held still across the
     ;; increment; answer THE PIN TOKEN (e mod 2^31), or -1 when the ring could not be claimed (THE FAILED RING).
     ;; The pin is noted as this thread's (rt_pin_note, above) and forgotten by its end.
     (wasm/defn retire_begin_read {:export true} []
       (wasm/let [base :- :i32 (rt_ring_base)
               e :- :i32 0
               now :- :i32 0
               discard :- :i32 0]
         (wasm/when (wasm/< base 0) (wasm/return -1))
         (wasm/set! e (wasm/atomic-load :i32 (wasm/global-get RETIRE_EPOCH_OFF)))
         (wasm/block pinned
           (wasm/loop again
             (wasm/set! discard (wasm/atomic-rmw-add :i32 (rt_ring_slot base e) 1))
             (wasm/set! now (wasm/atomic-load :i32 (wasm/global-get RETIRE_EPOCH_OFF)))
             (wasm/br-if pinned (wasm/= now e))
             ;; the epoch moved inside the window: a scan may have passed slot e -- release it, pin at the new epoch
             (rt_ring_dec (rt_ring_slot base e))
             (wasm/set! e now)
             (wasm/br again)))
         (wasm/set! e (wasm/bit-and e (wasm/global-get RT_PIN_TOKEN)))
         (rt_pin_note e)
         e))

     (wasm/defn retire_end_read {:export true} [epoch]
       (wasm/let [base :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_RING_BASE_OFF))]
         ;; 0: never claimed; RT_RING_FAILED: no pin was ever taken
         (wasm/when (wasm/<= base 0) (wasm/return 0))
         (rt_ring_dec (rt_ring_slot base epoch))
         (rt_pin_forget (wasm/bit-and epoch (wasm/global-get RT_PIN_TOKEN)))
         1))

     (wasm/defn retire_readers {:export true} [epoch]
       (wasm/let [base :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_RING_BASE_OFF))]
         (wasm/when (wasm/<= base 0) (wasm/return 0))
         (wasm/atomic-load :i32 (rt_ring_slot base epoch))))

     (wasm/defn retire_set_last_swept {:export true} [epoch]
       (wasm/atomic-store :i32 (wasm/global-get RETIRE_LAST_SWEPT_OFF) epoch)
       1)

     ;; lowest epoch in [last_swept .. current] with a live reader, else current —
     ;; eve getMinSafeEpoch over a WRAPPING counter. eve's epoch was 128-bit and
     ;; never wrapped; this one is an i32 retire_epoch_inc advances with a
     ;; wrapping add, so the loop runs over the floor's DISTANCE behind the
     ;; current epoch (read signed: the floor must trail it by less than 2^31,
     ;; which a consumer advancing the floor to minSafe, as eve's sweep did,
     ;; keeps) — a signed `e > cur` ended at once past 2^31 and answered the
     ;; negative current epoch under a pinned reader. Epoch 0 is scanned like any
     ;; other: the clamp to 1 eve's scan had (and this one copied) hid a reader
     ;; pinned before the first increment (vs/docs/reclaim/js-parity.md §4,
     ;; D-1 / S-1).
     (wasm/defn retire_min_safe_epoch {:export true} []
       (wasm/let [cur :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_EPOCH_OFF))
               base :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_RING_BASE_OFF))
               e :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_LAST_SWEPT_OFF))
               n :- :i32 0
               visited :- :i32 0]
         ;; L04 C4: the ring-slots counter -- slots this call visited, one
         ;; atomic add at exit (0 on the early returns below).
         (wasm/when (wasm/= base 0) (wasm/return cur))
         ;; THE FAILED RING (header): the gate stops at the floor as it stands
         (wasm/when (wasm/= base (wasm/global-get RT_RING_FAILED)) (wasm/return e))
         (wasm/set! n (wasm/- cur e))
         (wasm/when (wasm/< n 0) (wasm/return cur))          ;; the floor is ahead: nothing to scan
         (wasm/block d
           (wasm/loop step
             (wasm/set! visited (wasm/+ visited 1))
             (wasm/when (wasm/> (wasm/atomic-load :i32 (rt_ring_slot base e)) 0)
               (wasm/do (rt_cnt_add (wasm/global-get RT_CNT_RING_SLOTS_OFF) visited)
                        (wasm/return e)))
             (wasm/br-if d (wasm/= n 0))
             (wasm/set! e (wasm/+ e 1))
             (wasm/set! n (wasm/- n 1))
             (wasm/br step)))
         (rt_cnt_add (wasm/global-get RT_CNT_RING_SLOTS_OFF) visited)
         cur))

     ;; The epoch counters (L04 C1-C9 observability): ten i32 at out, the row's shape kept (program_runtime.vs
     ;; rt-kstat-epoch; the frozen pair links it) — list-n · retired · freed-now · swept · stale · overflow: the retired
     ;; list's, deleted with it (atom-domain Phase 3 Unit B: a mode-0 retire queues through the tally), so 0 —,
     ;; ring-slots (slots retire_min_safe_epoch visited, cumulative), sweeps (0, the list's), freed-mode2 (blocks freed
     ;; immediately in mode 2), refused (frees refused a foreign region's block). All atomics; shared across threads.
     (wasm/defn retire_counters {:export true} [out]
       (wasm/i32-store out 0 :memory data)
       (wasm/i32-store (wasm/+ out 4) 0 :memory data)
       (wasm/i32-store (wasm/+ out 8) 0 :memory data)
       (wasm/i32-store (wasm/+ out 12) 0 :memory data)
       (wasm/i32-store (wasm/+ out 16) 0 :memory data)
       (wasm/i32-store (wasm/+ out 20) 0 :memory data)
       (wasm/i32-store (wasm/+ out 24) (wasm/atomic-load :i32 (wasm/global-get RT_CNT_RING_SLOTS_OFF)) :memory data)
       (wasm/i32-store (wasm/+ out 28) 0 :memory data)
       (wasm/i32-store (wasm/+ out 32) (wasm/atomic-load :i32 (wasm/global-get RT_CNT_MODE2_OFF)) :memory data)
       (wasm/i32-store (wasm/+ out 36) (wasm/atomic-load :i32 (wasm/global-get RT_CNT_REFUSED_OFF)) :memory data)
       0)
   ])
