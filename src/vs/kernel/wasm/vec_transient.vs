;; vec_transient.vs — owner-stamped TRANSIENT vector: in-place mutation ops.
;;
;; B2 (Target B, array/list) — the kernel transient-vec op the
;; B02-mutable-vec-verdict.md named as the SINGLE prerequisite that
;; unblocks the B2 mutable-vec leaves (`push`/`pushAll`/`pushSpread`/
;; `aset`/`newArr`). Those leaves rely on in-place JS-array mutation
;; today (reader.js:1131, analyzer.js:224); the kernel vec
;; (vec.vs) ships ONLY persistent, content-addressed, sealed CoW ops
;; (`vec_conj` clones the tail leaf + seal_block + bakes a new root),
;; so there was no native target for an in-place append. This module
;; is that target.
;;
;; ── Why a NEW module (cannot extend vec.vs in place) ─────────────────
;; vec.vs is the PERSISTENT vec: every writer clones, re-seals, and
;; bakes a fresh root (rule-12 RCU/forget safe — an epoch-pinned reader
;; still holds the old bytes). A transient is the deliberate OPPOSITE:
;; it mutates one owned, UNSEALED block in place. Mixing the two reps in
;; one module invites a persistent writer to mutate a shared root by
;; accident. Mirroring set.vs (the 0xEE CHAMP reader that could not
;; compose hamt.vs), this module is self-contained: it imports ONLY
;; env/memory and re-states the vec layout constants locally, so it
;; compiles + tests standalone and a future splice carries no extra
;; cross-module imports.
;;
;; ── Transient discipline (Clojure's, on the slab) ───────────────────
;; Sound under CLAUDE.md rules 11 (auto-par thread-safety) + 12 (RCU):
;;   - A transient's root carries TRANSIENT in its descriptor (its owner:
;;     the thread that allocated it) and is tagged T_VEC_TRANSIENT (0x1B).
;;     It is NEVER seal_block'd → never content-addressed, never shared.
;;     The owner-guard traps any off-owner touch and every publishing store
;;     refuses it, so a transient never crosses the worker boundary (rule 11).
;;   - In-place mutation only ever rewrites bytes of an UNSEALED, owned
;;     block. No epoch-pinned reader holds a transient (it is unshared),
;;     so the use-after-free class (rule 12, eve/retire.js) cannot fire.
;;   - `persistent!` flips the tag back to T_VEC, clears TRANSIENT, and
;;     (collated build) seal_block's the now-frozen root + owned nodes.
;;     After that it is a normal immutable shareable vec.
;; This is exactly `(persistent! (reduce conj! (transient []) …))` on
;; the slab: the JS mirror is eve/vec.js `TransientVector` /
;; `transientVecConj` / `persistentVec` (different block layout — the
;; eve vec; this module is the KERNEL vec, vec.vs layout — but the same
;; discipline).
;;
;; ── Vec ROOT layout (vec.vs header; the bytes these ops touch) ───────
;;   off   0..255   the own header (placeholder type-CID + the core: inner-off, VERSION 3, FLAGS, SHA @32; 64..255 zero)
;;   off 256        type-tag: T_VEC 0x12 / T_VEC_TRANSIENT 0x1B (this module)
;;   off 257..260   count    i32
;;   off 261..264   shift    i32  (0 for a tail-only vec)
;;   off 265..268   tail_len i32  (0..32)
;;   off 269..272   pad      (0: written by every builder; no owner stamp — the owner is the descriptor's)
;;   off 273..336   tail slot  EXTCID_CORE B  (inner-off @ +273+16 = +289 → tail leaf block)
;;   off 337..400   trie slot  EXTCID_CORE B
;; LEAF node: off 265 (VEC_NODE_CHILDREN_OFF) + slot*EXTCID_CORE = the element
;;   slots (32 of them in a full node), each naming the element's block (invariant J).
;;
;; ── ABI ──────────────────────────────────────────────────────────────
;; The element arrives PRE-MARSHALED as a slot (EXTCID_CORE B) source, exactly
;; like vec.vs `vec_conj`'s `val_extcid_off` (NOT `vec_conj_off`'s
;; `val_off`, which stages the ExtCID via an alloc). The stage-then-push
;; wrapper `vec_push_mut_off(t,val_off)` (the sibling of `vec_conj_off`)
;; needs `alloc_block` for the staging slot and is part of the
;; alloc-bearing composition below — NOT in this pure module.
;;
;; Exports (all PURE over env/memory — no alloc, no seal, no host call):
;;   vec_push_mut(t_off, val_extcid_off)      → t_off | VEC_MUT_SPILL
;;   vec_assoc_mut(t_off, idx, val_extcid_off) → t_off | VEC_MUT_OOB | VEC_MUT_NOT_IN_TAIL
;;   vec_mark_transient(t_off, owner_id)      → t_off   (tag→0x1B, TRANSIENT on; owner_id unused)
;;   vec_unmark_transient(t_off)              → t_off   (tag→0x12, TRANSIENT off; the
;;                                                       guarded half of persistent!)
;;   vec_is_transient(t_off)                  → 0|1
;;   vec_transient_owner(t_off)               → the owner's allocator id (0 when not TRANSIENT)
;;
;; `vec_push_mut` IS vec.vs `vec_conj` Case-B (vec.vs:577) **minus the
;; clone, minus the new root, minus the seal**: when tail_len < 32, copy
;; the slot into the EXISTING tail leaf slot (one memory.copy —
;; no memset, no arena, rule-12-clean), bump tail_len + count IN PLACE,
;; return the same t_off. `vec_assoc_mut` is the in-place sibling of
;; vec.vs `vec_assoc_n` for an in-tail index.
;;
;; ── What is NOT in this pure module (the alloc/seal composition) ─────
;; These three lifecycle steps each need a kernel primitive this pure
;; reader deliberately omits; the INTEGRATOR composes them in the
;; collated kernel build (where the symbols resolve), exactly as B10's
;; `runtime_set_get` wrapper composes the marshaler around `set.vs`'s
;; pure `set_contains_off`:
;;   1. `vec_transient()` → alloc a root (alloc_vec_root, vec.vs:91) +
;;      an empty tail leaf (alloc_vec_node, vec.vs:431), then
;;      vec_mark_transient. (NEEDS alloc.)
;;   2. push-spill (tail full, tail_len == 32): this module returns
;;      VEC_MUT_SPILL; the collated op allocs a fresh owned leaf
;;      (alloc_vec_node) + pushes the old tail into the trie
;;      (push_tail, vec.vs:489 — but mutating owned interior nodes in
;;      place, the transient `_ownedInner` discipline of eve/vec.js
;;      pushTailTransient). (NEEDS alloc.)
;;   3. `persistent!` SEAL half: vec_unmark_transient (this module) then
;;      seal_block the root + every owned node (eve.vs seal_block). The
;;      tag MUST be T_VEC before the seal so the SHA matches a vec built the
;;      persistent way. (NEEDS seal_block.)
;;
;; ── Owner-guard (Act 5 Phase 1: THE TRANSIENT OWNER PROTOCOL, tally.vs) ──
;; Ownership is no longer in the block: the root carries TRANSIENT in its
;; descriptor (tally.vs tally_transient_mark) and its owner is the thread
;; that allocated it (its page owner against the instance's allocator id).
;; Every mutating op runs tally.vs tally_transient_guard on the root first:
;; a persisted root, a persistent vector or another thread's transient
;; traps (rule 11). The pad @+269 is a pad: every builder writes it 0 (it
;; lies inside the hashed payload 257..400, so a sealed root carries 0 and a
;; transient-built vector seals to the same digest as a persistent one).
;; `persistent!` (vec_persistent) clears TRANSIENT; a TRANSIENT root is
;; refused by every publishing store (atom.vs atom_cas, vars.vs vr_store).
;; The guard resolves only in the collated kernel (kernel-body): the pure
;; `body` is no longer a standalone module of its own.

(ns vs.kernel.wasm.vec-transient {:vs/lang true})

(def body
  '[
     ;; ── Imports ───────────────────────────────────────────────────
     (wasm/import env/memory :memory 1 32768 :shared :as data)

     ;; ── Vec layout constants (mirror vec.vs's VEC_* verbatim; the slot width is extcid.vs EXTCID_CORE, which
     ;;    runtime.vs — assembled apart with this body's twin — declares as its equal copy) ────────
     (wasm/global VECT_COUNT_OFF        257)
     (wasm/global VECT_TAIL_LEN_OFF     265)
     (wasm/global VECT_PAD_OFF          269)   ;; the root pad: 0, written by every builder (no owner stamp)
     (wasm/global VECT_NODE_CHILDREN_OFF 265)
     (wasm/global VECT_TYPE_TAG_OFF     256)
     (wasm/global VECT_T_VEC            0x12)
     (wasm/global VECT_T_VEC_TRANSIENT  0x1B)  ;; selector-safe: free in the tag set
                                            ;; {01 03 12-16 18 19 1A 80 A0 ED EE}
     (wasm/global VECT_TAIL_CAP         32)

     ;; ── per-instance current-thread-id: NO LONGER READ by any guard ────
     ;; The owner guard reads the allocator's id (tally.vs, THE TRANSIENT
     ;; OWNER PROTOCOL). This global and its setter remain only because the
     ;; mesh hosts call the setter by name (boot.vs lk_host_roots,
     ;; vs/wasm-threads/transform.py SETTER_EXPORTS, scripts/check-keep-list);
     ;; their retirement is one change across those three (open item, STATUS).
     (wasm/global VECT_CURRENT_THREAD_ID {:mut :i32} 0)

     ;; vec_transient_set_current_thread_id(tid) -> tid (see above).
     (wasm/defn vec_transient_set_current_thread_id {:export true :return :i32} [tid]
       (wasm/global-set VECT_CURRENT_THREAD_ID tid)
       tid)

     ;; vec_transient_guard_owner(t) -- the owner guard: t is a TRANSIENT
     ;; root of this thread's (tally.vs tally_transient_guard), else trap.
     (wasm/defn- vec_transient_guard_owner {:return :none} [t_off]
       (wasm/drop (tally_transient_guard t_off)))

     ;; ── vec_push_mut — IN-PLACE tail append (conj! hot path) ───────
     ;;
     ;;   vec_push_mut(t_off, val_extcid_off) → t_off | VEC_MUT_SPILL(-2)
     ;;
     ;; vec.vs vec_conj Case-B (vec.vs:577) MINUS the clone / new-root /
     ;; seal. When the tail has room, copy the slot into the
     ;; existing tail leaf's slot[tail_len], then bump tail_len + count
     ;; in the SAME root. Returns the same t_off (transient identity).
     ;; Tail full → VEC_MUT_SPILL (-2): the pure path cannot alloc a
     ;; fresh leaf; the collated op handles the spill (see header §2).
     (wasm/defn vec_push_mut {:export true :return :i32}
         [t_off :- :i32 val_extcid_off :- :i32]
       (vec_transient_guard_owner t_off)
       (wasm/let [tail_len :- :i32
                 (wasm/i32-load (wasm/+ t_off (wasm/global-get VECT_TAIL_LEN_OFF))
                             :memory data)]
         ;; --- spill: tail full, needs alloc (integrator composition) ---
         (wasm/when (wasm/>=u tail_len (wasm/global-get VECT_TAIL_CAP))
           (wasm/return -2))
         (wasm/let [cnt  :- :i32
                   (wasm/i32-load (wasm/+ t_off (wasm/global-get VECT_COUNT_OFF))
                               :memory data)
                 leaf :- :i32
                   (eve_slot_child (wasm/+ t_off (wasm/global-get VECT_TAIL_SLOT_OFF)))
                 dst  :- :i32
                   (wasm/+ leaf
                        (wasm/+ (wasm/global-get VECT_NODE_CHILDREN_OFF)
                             (wasm/* tail_len (wasm/global-get EXTCID_CORE))))
                 ;; the leaf's allocation (its bitmap page header, PHV2 block
                 ;; size @ page+24): an exact-size tail leaf (vec.vs
                 ;; alloc_vec_leaf, SEAL lane) holds fewer than 32 slots — a
                 ;; push past them is refused with -4, the documented "fall
                 ;; back to the persistent path" sentinel
                 asize :- :i32
                   (wasm/i32-load (wasm/+ (wasm/+ 65536
                                         (wasm/* (wasm/div-u (wasm/- leaf 65536) 1048576)
                                              1048576))
                                    24)
                               :memory data)]
           (wasm/when (wasm/bit-and (wasm/>=u asize (wasm/+ (wasm/global-get VECT_NODE_CHILDREN_OFF) (wasm/global-get EXTCID_CORE)))
                              (wasm/<u (wasm/div-u (wasm/- asize (wasm/global-get VECT_NODE_CHILDREN_OFF)) (wasm/global-get EXTCID_CORE))
                                       (wasm/+ tail_len 1)))
             (wasm/return -4))
           ;; in-place slot copy into the existing tail leaf slot
           (wasm/memory-copy dst val_extcid_off (wasm/global-get EXTCID_CORE)
                          :memory data)
           ;; bump tail_len + count in place — no clone, no new root
           (wasm/i32-store (wasm/+ t_off (wasm/global-get VECT_TAIL_LEN_OFF))
                        (wasm/+ tail_len 1) :memory data)
           (wasm/i32-store (wasm/+ t_off (wasm/global-get VECT_COUNT_OFF))
                        (wasm/+ cnt 1) :memory data)
           (wasm/return t_off)
           (wasm/unreachable))))

     ;; ── vec_assoc_mut — IN-PLACE indexed set (assoc!/aset hot path) ─
     ;;
     ;;   vec_assoc_mut(t_off, idx, val_extcid_off)
     ;;     → t_off | VEC_MUT_OOB(-1) | VEC_MUT_NOT_IN_TAIL(-3)
     ;;
     ;; vec.vs vec_assoc_n in-tail case (vec.vs:957) MINUS the clone.
     ;; idx must be in [0, count). When idx lands in the tail
     ;; (idx >= count - tail_len) copy the slot over the
     ;; existing slot in place (count unchanged). An idx in the TRIE
     ;; (idx < tail_start) needs a path-copy + alloc → VEC_MUT_NOT_IN_TAIL.
     (wasm/defn vec_assoc_mut {:export true :return :i32}
         [t_off :- :i32 idx :- :i32 val_extcid_off :- :i32]
       (vec_transient_guard_owner t_off)
       (wasm/let [cnt :- :i32
                 (wasm/i32-load (wasm/+ t_off (wasm/global-get VECT_COUNT_OFF))
                             :memory data)]
         (wasm/when (wasm/< idx 0)      (wasm/return -1))
         (wasm/when (wasm/>= idx cnt)   (wasm/return -1))
         (wasm/let [tail_len   :- :i32
                   (wasm/i32-load (wasm/+ t_off (wasm/global-get VECT_TAIL_LEN_OFF))
                               :memory data)
                 tail_start :- :i32 (wasm/- cnt tail_len)]
           ;; trie index — needs path-copy + alloc (integrator composition)
           (wasm/when (wasm/< idx tail_start) (wasm/return -3))
           (wasm/let [leaf :- :i32
                     (eve_slot_child (wasm/+ t_off (wasm/global-get VECT_TAIL_SLOT_OFF)))
                   dst  :- :i32
                     (wasm/+ leaf
                          (wasm/+ (wasm/global-get VECT_NODE_CHILDREN_OFF)
                               (wasm/* (wasm/- idx tail_start)
                                    (wasm/global-get EXTCID_CORE))))]
             (wasm/memory-copy dst val_extcid_off (wasm/global-get EXTCID_CORE)
                            :memory data)
             (wasm/return t_off)
             (wasm/unreachable)))))

     ;; ── vec_mark_transient — make the root an owned transient ──────
     ;;   tag@+256 := T_VEC_TRANSIENT, TRANSIENT on its descriptor (the
     ;;   root must be this thread's allocation — tally_transient_mark
     ;;   traps otherwise); the pad stays 0. owner_id is unused (ABI).
     (wasm/defn vec_mark_transient {:export true :return :i32}
         [t_off :- :i32 owner_id :- :i32]
       (wasm/i32-store8 (wasm/+ t_off (wasm/global-get VECT_TYPE_TAG_OFF))
                     (wasm/global-get VECT_T_VEC_TRANSIENT) :memory data)
       (wasm/drop (tally_transient_mark t_off))
       t_off)

     ;; ── vec_unmark_transient — the guarded half of persistent! ─────
     ;;   owner guard, tag@+256 := T_VEC, TRANSIENT off. The seal_block of
     ;;   the frozen root + owned nodes is the caller's (vec_persistent);
     ;;   the tag MUST be T_VEC before that seal (seal_block's mask
     ;;   dispatch reads it — header §3).
     (wasm/defn vec_unmark_transient {:export true :return :i32}
         [t_off :- :i32]
       (vec_transient_guard_owner t_off)
       (wasm/i32-store8 (wasm/+ t_off (wasm/global-get VECT_TYPE_TAG_OFF))
                     (wasm/global-get VECT_T_VEC) :memory data)
       (wasm/drop (tally_transient_clear t_off))
       (wasm/i32-store (wasm/+ t_off 412) 0 :memory data)   ;; Phase 3b: publication clears the hash-word cache
       (wasm/i32-store8 (wasm/+ t_off 416) 0 :memory data)   ;; (vec.vs VEC_HASH_OFF / VEC_HASH_FLAG_OFF — v3 offsets, re-composition)
       t_off)

     ;; ── vec_is_transient — 1 iff tag@+256 == T_VEC_TRANSIENT ───────
     (wasm/defn vec_is_transient {:export true :return :i32}
         [t_off :- :i32]
       (wasm/= (wasm/i32-load8-u (wasm/+ t_off (wasm/global-get VECT_TYPE_TAG_OFF))
                           :memory data)
            (wasm/global-get VECT_T_VEC_TRANSIENT)))

     ;; ── vec_transient_owner — the owner's allocator id: the root's page
     ;;    owner while TRANSIENT, 0 otherwise (nothing is read from the block)
     (wasm/defn vec_transient_owner {:export true :return :i32}
         [t_off :- :i32]
       (wasm/if (tally_transient_p t_off) (read_page_owner (page_of t_off)) 0))
   ])

;; ============================================================================
;; ALLOC/SEAL LIFECYCLE (kernel.wasm splice composition) — SOURCE OF TRUTH
;; ============================================================================
;;
;; The three alloc/seal-bearing lifecycle ops deliberately live OUTSIDE this
;; pure module's `body` (this module imports only env/memory; alloc_block /
;; seal_block do not resolve here). They are composed IN kernel.wasm — where
;; the real primitives are name-visible exports — by
;; a WABT splice, and pinned by
;; test/v_vsinvs_b2_transient_lifecycle_test.mjs (execution + seal-SHA parity
;; against the persistent reduce-conj reference). The WAT below is the
;; source of truth, mirrored VERBATIM in that splice script. When this module
;; is collated into kernel.vs's require graph, these become wasm/defn forms over
;; alloc_vec_root / alloc_vec_node / seal_block directly and the splice
;; retires.
;;
;;   vec_transient(ow) → t | negative
;;     alloc_vec_root (vec.vs:91) + alloc_vec_node (vec.vs:431) for an empty
;;     OWNED tail leaf + vec_mark_transient. The owner param `ow` matches
;;     vec_mark_transient's signature. Both private vec.vs allocators are
;;     re-composed 1:1 from the exported primitives (alloc_block +
;;     init_block_extcid + write_block_type_tag + placeholder-CID stores).
;;
;;   vec_push_mut_spill(t, vx) → t | -4 | negative
;;     Tail has room → delegates to the proven $vec_push_mut. Tail full
;;     (push_mut's -2) with trie EMPTY → the SINGLE-LEVEL spill, vec_conj C1
;;     in place: the old tail leaf is FROZEN (no in-place op ever touches the
;;     trie again), sealed eagerly (the "seal before any parent references
;;     it" contract), and becomes the trie; a fresh owned leaf takes vx;
;;     shift stays 0, tail_len := 1, count += 1 — all in place on the same
;;     root. Tail full with trie NON-empty → -4 (VEC_MUT_SPILL_DEEP): the
;;     multi-level push_tail walk (vec.vs:489 under eve/vec.js
;;     pushTailTransient:824's _ownedInner discipline) is NOT composed in the
;;     splice — DOCUMENTED BOUNDARY (supports counts 0..64: one tail + one
;;     spilled leaf); callers fall back to persistent vec_conj / the collated
;;     build. -2 from this op means alloc failure (propagated), never spill.
;;
;;   vec_persistent(t) → t
;;     the owner guard, then the unmark FIRST — seal_block's mask dispatch
;;     reads the tag, so tag→T_VEC MUST precede the seal (header §3); the
;;     pad @+269 inside the hashed payload (257..400) is 0 from construction
;;     (Act 5 Phase 1: no owner stamp). THEN the REAL seal_block (eve.vs)
;;     over tail leaf, trie node, root, with the parent slots rewritten
;;     whole (eve.vs slot_store).
;;     Empty transient: the never-used tail slot is zeroed so the sealed
;;     root is SHA-IDENTICAL to vec_create()'s; the abandoned empty leaf
;;     stays allocated (never-free posture, same as vec_conj_off staging).
;;
;; ============================================================================

;; ============================================================================
;; ALLOC/SEAL LIFECYCLE — NATIVE `.vs` PORT (collated into kernel.vs)
;; ============================================================================
;;
;; The three alloc/seal-bearing lifecycle exports (`vec_transient`,
;; `vec_push_mut_spill`, `vec_persistent`) plus their two private helpers
;; (`vtl_alloc_vec_node` and a slot writer, now eve.vs slot_store) were previously WABT-INJECTED into
;; kernel.wasm by a WABT splice; their `.vs`
;; source was never written. That, together with the 6 pure ops in `body`
;; above (spliced the same way), is the
;; "byte-identity impossible" debt: the
;; from-source kernel rebuild produced 358 exports, and the 9 b2 transient-vec
;; exports had to be re-spliced to reach 367.
;;
;; The forms below are that missing source — reversed 1:1 from the splice
;; script's WAT (the splice script itself, pinned by
;; test/v_vsinvs_b2_transient_lifecycle_test.mjs; the v2 WAT is in git history),
;; rendered in the wasm/-form DSL the rest of the kernel uses. They are NOT in the
;; pure `body` (standalone, env/memory only): they call alloc/seal primitives
;; that only resolve in the COLLATED kernel module — alloc_block (alloc.vs),
;; init_block_extcid / write_block_type_tag / seal_block / slot_store
;; (eve.vs), and the pure-op sibling vec_push_mut (this module). `kernel.vs`
;; stitches `kernel-body` (pure globals + pure ops + these) into its require
;; graph; once the from-source rebuild carries `kernel-body`, BOTH b2 splices
;; retire and byte-reproducibility tightens (the list/xxhash divergences
;; remain separate — recon §4).
;;
;; Layout beyond the pure header (vec.vs:61-76 + eve.vs slot region):
;;   shift@+261 tail_slot@+273 trie_slot@+337 trie_inner@+353 root_payload 144
;;   node_flags@+257 node_payload 2056 root_class 7 node_class 12; a slot is
;;   written whole by eve.vs slot_store; placeholder type-CIDs ROOT 0x5555/0x6666,
;;   NODE 0x7777/0x8888 (== vec.vs VEC_ROOT_CID / VEC_NODE_CID, re-stated
;;   locally to keep this module's globals self-named).

(def lifecycle-globals
  '[ (wasm/global VECT_ROOT_CID_LO :- :i64 6148914691236517205N)   ;; 0x5555...
     (wasm/global VECT_ROOT_CID_HI :- :i64 7378697629483820646N)   ;; 0x6666...
     (wasm/global VECT_NODE_CID_LO :- :i64 8608480567731124087N)   ;; 0x7777...
     (wasm/global VECT_NODE_CID_HI :- :i64 -8608480567731124088N)  ;; 0x8888...
     (wasm/global VECT_NODE_FLAGS_OFF 257)   ;; node flags (== count-off in a root)
     (wasm/global VECT_SHIFT_OFF      261)
     (wasm/global VECT_TAIL_SLOT_OFF  273)   ;; the tail slot (vec.vs VEC_TAIL_OFF)
     (wasm/global VECT_TRIE_SLOT_OFF  337)   ;; the trie slot (vec.vs VEC_TRIE_OFF = VEC_TAIL_OFF + EXTCID_CORE)
     (wasm/global VECT_ROOT_PAYLOAD   144)   ;; seal payload span for the root (vec.vs VEC_ROOT_PAYLOAD)
     (wasm/global VECT_NODE_PAYLOAD   2056)  ;; seal payload span for a leaf/node (vec.vs VEC_NODE_PAYLOAD)
     (wasm/global VECT_ROOT_CLASS     7)     ;; alloc class for the 576-B root (vec.vs VEC_META_OFF + 8 ≤ 576)
     (wasm/global VECT_NODE_CLASS     12)    ;; alloc class for the 3,200-B node (vec.vs VEC_NODE_SIZE 2313)
     ])

(def lifecycle
  '[
     ;; ── vtl_alloc_vec_node — 1:1 of vec.vs alloc_vec_node (private there) ─
     ;; alloc class 12 → init the own header → placeholder VEC_NODE_CID →
     ;; T_VEC tag → zero the payload (flags + pad + 32 child slots).
     ;; No memset-on-reuse: the fill is the BUILDER fully initialising a fresh
     ;; owned block, not scrubbing a freed one (rule 12).
     (wasm/defn- vtl_alloc_vec_node {:return :i32} []
       (wasm/let [b :- :i32 (alloc_block (wasm/global-get VECT_NODE_CLASS))]
         (wasm/when (wasm/< b 0) (wasm/return b))
         (init_block_extcid b)
         (wasm/i64-store (wasm/+ b 0) (wasm/global-get VECT_NODE_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ b 8) (wasm/global-get VECT_NODE_CID_HI) :memory data)
         (write_block_type_tag b (wasm/global-get VECT_T_VEC))
         (wasm/memory-fill (wasm/+ b (wasm/global-get VECT_NODE_FLAGS_OFF)) 0
                        (wasm/global-get VECT_NODE_PAYLOAD) :memory data)
         b))

     ;; ── vec_transient(ow) → t | negative ────────────────────────────────
     ;; alloc_vec_root + an empty OWNED tail leaf + mark transient (inline:
     ;; tag 0x1B, the pad 0, TRANSIENT on the root's descriptor). The
     ;; creating thread owns by construction: the root is its allocation
     ;; (`ow` is retained for ABI compatibility). Root allocated first, leaf
     ;; second (matches the splice WAT ordering).
     (wasm/defn vec_transient {:export true :return :i32} [ow]
       (wasm/let [root :- :i32 (alloc_block (wasm/global-get VECT_ROOT_CLASS))]
         (wasm/when (wasm/< root 0) (wasm/return root))
         (wasm/let [leaf :- :i32 (vtl_alloc_vec_node)]
           (wasm/when (wasm/< leaf 0) (wasm/return leaf))
           (init_block_extcid root)
           (wasm/i64-store (wasm/+ root 0) (wasm/global-get VECT_ROOT_CID_LO) :memory data)
           (wasm/i64-store (wasm/+ root 8) (wasm/global-get VECT_ROOT_CID_HI) :memory data)
           (wasm/i32-store (wasm/+ root (wasm/global-get VECT_COUNT_OFF)) 0 :memory data)
           (wasm/i32-store (wasm/+ root (wasm/global-get VECT_SHIFT_OFF)) 0 :memory data)
           (wasm/i32-store (wasm/+ root (wasm/global-get VECT_TAIL_LEN_OFF)) 0 :memory data)
           (wasm/memory-fill (wasm/+ root (wasm/global-get VECT_TRIE_SLOT_OFF)) 0
                          (wasm/global-get EXTCID_CORE) :memory data)
           (slot_store (wasm/+ root (wasm/global-get VECT_TAIL_SLOT_OFF)) leaf)
           (write_block_type_tag root (wasm/global-get VECT_T_VEC_TRANSIENT))
           (wasm/i32-store (wasm/+ root (wasm/global-get VECT_PAD_OFF)) 0 :memory data)   ;; the pad (rule 12: every hashed field set)
           ;; the linear-owner marker (vec.vs VEC_META_OFF + 4 = +408, past the metadata slot @404): this builder allocates a vec
           ;; root without init_vec_root_block, so it writes the cell itself -- 0 (rule 12: the class-7 block holds its last
           ;; tenant's bytes; and a clone shares its source's trie, which the linear conj must never free). vec.vs's own global,
           ;; spliced before this lifecycle (kernel.vs: vc/body, then vt/kernel-body).
           (wasm/i32-store (wasm/+ root (wasm/+ (wasm/global-get VEC_META_OFF) 4)) 0 :memory data)
           ;; the metadata slot (vec.vs VEC_META_OFF = +404; 0 = none), the cell init_vec_root_block writes for every other root builder: the
           ;; block is as its last tenant left it, and retire.vs root_meta reads this word as a metadata pointer on the persistent vector
           ;; `persistent!` makes of this root (MEASURED, L06-r2 g8: -1 on a root that landed on a 0xFF-filled freed block). One store, the
           ;; correct value (rule 12): never a memset of the block. A clone drops its source's metadata, as Clojure's `transient` does.
           (wasm/i32-store (wasm/+ root (wasm/global-get VEC_META_OFF)) 0 :memory data)
           (wasm/drop (tally_transient_mark root))   ;; THE TRANSIENT OWNER PROTOCOL: the root is this thread's transient
           root)))

     ;; ── vec_push_mut_spill(t,vx) → t | -4 | negative ────────────────────
     ;; Tail has room → delegate to $vec_push_mut. Tail full (its -2) with an
     ;; EMPTY trie → single-level spill (vec_conj C1 in place): freeze + seal
     ;; the old tail leaf, make it the trie, a fresh owned leaf takes vx. Tail
     ;; full with a NON-empty trie → -4 (VEC_MUT_SPILL_DEEP): the multi-level
     ;; push_tail walk is a documented boundary; caller falls back to the
     ;; persistent path. A -2 out of $vec_push_mut here can only be spill (the
     ;; op never allocs); a negative from vtl_alloc_vec_node is alloc failure,
     ;; propagated.
     (wasm/defn vec_push_mut_spill {:export true :return :i32} [t vx]
       (vec_transient_guard_owner t)
       (wasm/let [r :- :i32 (vec_push_mut t vx)]
         (wasm/when (wasm/not= r -2) (wasm/return r))
         (wasm/when (wasm/not= (eve_slot_child (wasm/+ t (wasm/global-get VECT_TRIE_SLOT_OFF))) 0)
           (wasm/return -4))
         (wasm/let [cnt      :- :i32
                   (wasm/i32-load (wasm/+ t (wasm/global-get VECT_COUNT_OFF)) :memory data)
                 old_tail :- :i32
                   (eve_slot_child (wasm/+ t (wasm/global-get VECT_TAIL_SLOT_OFF)))
                 leaf     :- :i32 (vtl_alloc_vec_node)]
           (wasm/when (wasm/< leaf 0) (wasm/return leaf))
           ;; old tail is frozen from here on → seal eagerly, ride its SHA in
           ;; the trie slot (the "seal before any parent references it" rule).
           (seal_block old_tail (wasm/global-get VECT_NODE_PAYLOAD))
           (wasm/memory-copy (wasm/+ leaf (wasm/global-get VECT_NODE_CHILDREN_OFF)) vx
                          (wasm/global-get EXTCID_CORE) :memory data)
           (slot_store (wasm/+ t (wasm/global-get VECT_TRIE_SLOT_OFF)) old_tail)
           (slot_store (wasm/+ t (wasm/global-get VECT_TAIL_SLOT_OFF)) leaf)
           (wasm/i32-store (wasm/+ t (wasm/global-get VECT_SHIFT_OFF)) 0 :memory data)
           (wasm/i32-store (wasm/+ t (wasm/global-get VECT_TAIL_LEN_OFF)) 1 :memory data)
           (wasm/i32-store (wasm/+ t (wasm/global-get VECT_COUNT_OFF)) (wasm/+ cnt 1) :memory data)
           t)))

     ;; ── vec_persistent(t) → t ───────────────────────────────────────────
     ;; the owner guard, then unmark FIRST (tag→T_VEC, TRANSIENT off) —
     ;; seal_block's mask dispatch reads the tag, so the tag MUST be T_VEC
     ;; before the seal (the pad @+269 is 0 from construction). THEN
     ;; seal tail leaf, trie node, root, refreshing the parent slots' SHA
     ;; copies (eager-seal). Empty vec: zero the never-used tail slot so the
     ;; sealed root is SHA-identical to vec_create()'s; the abandoned empty
     ;; leaf stays allocated (never-free posture, same as vec_conj_off).
     (wasm/defn vec_persistent {:export true :return :i32} [t]
       (vec_transient_guard_owner t)
       (wasm/let [cnt  :- :i32
                 (wasm/i32-load (wasm/+ t (wasm/global-get VECT_COUNT_OFF)) :memory data)
               tail :- :i32
                 (eve_slot_child (wasm/+ t (wasm/global-get VECT_TAIL_SLOT_OFF)))
               trie :- :i32
                 (eve_slot_child (wasm/+ t (wasm/global-get VECT_TRIE_SLOT_OFF)))]
         (wasm/i32-store8 (wasm/+ t (wasm/global-get VECT_TYPE_TAG_OFF))
                       (wasm/global-get VECT_T_VEC) :memory data)
         (wasm/drop (tally_transient_clear t))   ;; persistent!: the root is no transient's any more
         (wasm/when (wasm/zero? cnt)
           (wasm/do
             (wasm/memory-fill (wasm/+ t (wasm/global-get VECT_TAIL_SLOT_OFF)) 0
                            (wasm/global-get EXTCID_CORE) :memory data)
             (seal_block t (wasm/global-get VECT_ROOT_PAYLOAD))
             (wasm/return t)))
         (wasm/when (wasm/not= tail 0)
           (wasm/do
             (seal_block tail (wasm/global-get VECT_NODE_PAYLOAD))
             (slot_store (wasm/+ t (wasm/global-get VECT_TAIL_SLOT_OFF)) tail)))
         (wasm/when (wasm/not= trie 0)
           (wasm/do
             (seal_block trie (wasm/global-get VECT_NODE_PAYLOAD))
             (slot_store (wasm/+ t (wasm/global-get VECT_TRIE_SLOT_OFF)) trie)))
         (seal_block t (wasm/global-get VECT_ROOT_PAYLOAD))
         t))

     ;; ── vec_transient_of(vec, ow) → t | negative ─────────────────────────
     ;; (2026-09-03, B5 (3) — the B1 census row "ctor semantics differ:
     ;; kernel mints EMPTY, eve clones a persistent vec".) eve transientVec
     ;; (vec.js): read the persistent root's header, CLONE the tail leaf so
     ;; the transient owns it, share the trie. Here: a fresh class-7 root
     ;; whose payload (257..400: count/shift/tail_len/pad/tail/trie slots)
     ;; is copied from `vec`, a fresh owned leaf holding a copy of the
     ;; source tail's payload, the tail slot repointed at that leaf, the
     ;; trie slot left pointing at the SHARED (sealed, persistent) trie,
     ;; then the transient mark: the pad 0 (the copied payload carries the
     ;; source's pad) and TRANSIENT on the root's descriptor (this thread's
     ;; allocation; `ow` retained for ABI compatibility). The source vec is
     ;; untouched.
     ;; vec_push_mut_spill's -4 boundary (non-empty trie) still applies to
     ;; a clone whose source already spilled — the caller's fallback.
     (wasm/defn vec_transient_of {:export true :return :i32} [vec ow]
       (wasm/let [root :- :i32 (alloc_block (wasm/global-get VECT_ROOT_CLASS))]
         (wasm/when (wasm/< root 0) (wasm/return root))
         (wasm/let [leaf     :- :i32 (vtl_alloc_vec_node)
                 old_tail :- :i32
                   (eve_slot_child (wasm/+ vec (wasm/global-get VECT_TAIL_SLOT_OFF)))]
           (wasm/when (wasm/< leaf 0) (wasm/return leaf))
           (init_block_extcid root)
           (wasm/i64-store (wasm/+ root 0) (wasm/global-get VECT_ROOT_CID_LO) :memory data)
           (wasm/i64-store (wasm/+ root 8) (wasm/global-get VECT_ROOT_CID_HI) :memory data)
           ;; payload copy: count · shift · tail_len · pad · tail slot · trie slot
           (wasm/memory-copy (wasm/+ root (wasm/global-get VECT_NODE_FLAGS_OFF))
                          (wasm/+ vec (wasm/global-get VECT_NODE_FLAGS_OFF))
                          (wasm/global-get VECT_ROOT_PAYLOAD) :memory data)
           ;; the tail leaf is CLONED into the fresh owned leaf (an empty
           ;; source tail slot leaves the zero-filled leaf as is)
           ;; (flags + pad + the source's tail_len slots: the source may be
           ;; an exact-size leaf, and its bytes past tail_len are not the
           ;; transient's — SEAL lane, 2026-09-26)
           (wasm/when old_tail
             (wasm/memory-copy (wasm/+ leaf (wasm/global-get VECT_NODE_FLAGS_OFF))
                            (wasm/+ old_tail (wasm/global-get VECT_NODE_FLAGS_OFF))
                            (wasm/+ 8 (wasm/* (wasm/i32-load (wasm/+ vec (wasm/global-get VECT_TAIL_LEN_OFF))
                                                    :memory data)
                                        (wasm/global-get EXTCID_CORE)))
                            :memory data))
           (slot_store (wasm/+ root (wasm/global-get VECT_TAIL_SLOT_OFF)) leaf)
           (write_block_type_tag root (wasm/global-get VECT_T_VEC_TRANSIENT))
           (wasm/i32-store (wasm/+ root (wasm/global-get VECT_PAD_OFF)) 0 :memory data)   ;; the pad (rule 12: every hashed field set)
           ;; the linear-owner marker (vec.vs VEC_META_OFF + 4 = +408, past the metadata slot @404): this builder allocates a vec
           ;; root without init_vec_root_block, so it writes the cell itself -- 0 (rule 12: the class-7 block holds its last
           ;; tenant's bytes; and a clone shares its source's trie, which the linear conj must never free). vec.vs's own global,
           ;; spliced before this lifecycle (kernel.vs: vc/body, then vt/kernel-body).
           (wasm/i32-store (wasm/+ root (wasm/+ (wasm/global-get VEC_META_OFF) 4)) 0 :memory data)
           ;; the metadata slot (vec.vs VEC_META_OFF = +404; 0 = none), the cell init_vec_root_block writes for every other root builder: the
           ;; block is as its last tenant left it, and retire.vs root_meta reads this word as a metadata pointer on the persistent vector
           ;; `persistent!` makes of this root (MEASURED, L06-r2 g8: -1 on a root that landed on a 0xFF-filled freed block). One store, the
           ;; correct value (rule 12): never a memset of the block. A clone drops its source's metadata, as Clojure's `transient` does.
           (wasm/i32-store (wasm/+ root (wasm/global-get VEC_META_OFF)) 0 :memory data)
           (wasm/drop (tally_transient_mark root))   ;; THE TRANSIENT OWNER PROTOCOL: the root is this thread's transient
           root)))

     ;; ── vec_pop_mut(t) → t | -1 | -4 ─────────────────────────────────────
     ;; (2026-09-03, B5 (3) — the census miss "no kernel pop_mut".) eve
     ;; transientVecPop (vec.js): tail_len > 1 → clear the last tail slot in
     ;; place, tail_len-- and count--; the last tail element with an EMPTY
     ;; trie → the transient is empty (slot cleared, both counters 0);
     ;; the last tail element with a SINGLE-LEVEL trie (shift 0: the trie IS
     ;; the spilled 32-leaf) → that leaf is cloned into a fresh OWNED tail
     ;; (never mutate the shared, sealed trie leaf), the trie slot is
     ;; cleared, tail_len := 32; a deeper trie → -4 (VEC_MUT_SPILL_DEEP, the
     ;; same documented boundary as vec_push_mut_spill — caller falls back
     ;; to the persistent vec_pop). -1 = pop on an empty transient.
     (wasm/defn vec_pop_mut {:export true :return :i32} [t]
       (vec_transient_guard_owner t)
       (wasm/let [cnt      :- :i32
                 (wasm/i32-load (wasm/+ t (wasm/global-get VECT_COUNT_OFF)) :memory data)
               tail_len :- :i32
                 (wasm/i32-load (wasm/+ t (wasm/global-get VECT_TAIL_LEN_OFF)) :memory data)
               leaf     :- :i32
                 (eve_slot_child (wasm/+ t (wasm/global-get VECT_TAIL_SLOT_OFF)))
               trie     :- :i32
                 (eve_slot_child (wasm/+ t (wasm/global-get VECT_TRIE_SLOT_OFF)))
               shift    :- :i32
                 (wasm/i32-load (wasm/+ t (wasm/global-get VECT_SHIFT_OFF)) :memory data)
               nl       :- :i32 0]
         (wasm/when (wasm/zero? cnt) (wasm/return -1))
         (wasm/when (wasm/>u tail_len 1)
           (wasm/memory-fill (wasm/+ leaf (wasm/+ (wasm/global-get VECT_NODE_CHILDREN_OFF)
                                         (wasm/* (wasm/- tail_len 1) (wasm/global-get EXTCID_CORE))))
                          0 (wasm/global-get EXTCID_CORE) :memory data)
           (wasm/i32-store (wasm/+ t (wasm/global-get VECT_TAIL_LEN_OFF)) (wasm/- tail_len 1) :memory data)
           (wasm/i32-store (wasm/+ t (wasm/global-get VECT_COUNT_OFF)) (wasm/- cnt 1) :memory data)
           (wasm/return t))
         ;; tail_len == 1: the tail empties
         (wasm/when (wasm/zero? trie)
           (wasm/memory-fill (wasm/+ leaf (wasm/global-get VECT_NODE_CHILDREN_OFF))
                          0 (wasm/global-get EXTCID_CORE) :memory data)
           (wasm/i32-store (wasm/+ t (wasm/global-get VECT_TAIL_LEN_OFF)) 0 :memory data)
           (wasm/i32-store (wasm/+ t (wasm/global-get VECT_COUNT_OFF)) 0 :memory data)
           (wasm/return t))
         (wasm/when (wasm/not= shift 0) (wasm/return -4))
         ;; single-level trie: its 32-leaf becomes the owned tail (cloned)
         (wasm/set! nl (vtl_alloc_vec_node))
         (wasm/when (wasm/< nl 0) (wasm/return nl))
         (wasm/memory-copy (wasm/+ nl (wasm/global-get VECT_NODE_FLAGS_OFF))
                        (wasm/+ trie (wasm/global-get VECT_NODE_FLAGS_OFF))
                        (wasm/global-get VECT_NODE_PAYLOAD) :memory data)
         (slot_store (wasm/+ t (wasm/global-get VECT_TAIL_SLOT_OFF)) nl)
         (wasm/memory-fill (wasm/+ t (wasm/global-get VECT_TRIE_SLOT_OFF)) 0
                        (wasm/global-get EXTCID_CORE) :memory data)
         (wasm/i32-store (wasm/+ t (wasm/global-get VECT_TAIL_LEN_OFF)) (wasm/global-get VECT_TAIL_CAP) :memory data)
         (wasm/i32-store (wasm/+ t (wasm/global-get VECT_COUNT_OFF)) (wasm/- cnt 1) :memory data)
         t))
   ])

;; ── kernel-body: the COLLATABLE surface for kernel.vs's require graph.
;; No (wasm/import env/memory …) — kernel.vs's module-body supplies it once. It is
;; the pure `body` MINUS its leading import, plus the lifecycle globals + ops:
;;   globals + 6 pure ops  (from `body`)  ++  lifecycle-globals ++ lifecycle
;; The pure `body` above is preserved untouched as the standalone module +
;; parity surface (test/v_vsinvs_b2_transient_vec_parity_test.mjs).
(def kernel-body
  (reduce into []
    [ (vec (rest body))    ;; drop the leading (wasm/import env/memory …)
      lifecycle-globals
      lifecycle ]))
