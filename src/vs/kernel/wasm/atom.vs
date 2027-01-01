;; atom.vs — seqlock CAS swap primitive.
;;
;; Implements invariant F's transactional-swap protocol: the
;; `ATOM` slab block holds a seqlock-protected 64-B slot (EXTCID_CORE)
;; referencing the atom's current value. Writers CAS a version
;; counter from (v, clear) → (v, WIP) → (v+2, clear), with the
;; 64-byte slot rewritten in place between the two CAS's.
;; Readers double-read the version around the slot copy and
;; retry on WIP or on a version mismatch.
;;
;; Single value slot (ExtCID v3, aegis/docs/extcid-v3/FORMAT.md §2.1: the
;; value's core, written by eve.vs slot_store_root) with direct $data
;; writes — no env/scratch memory anywhere, and no two-slot staging.
;;
;; ATOM block layout (class 5 = 128 B; 96 B used — ATOM_CLASS_IDX):
;;
;;   off 0..15    type_cid      16 B   — ATOM_CID (not assigned yet:
;;                                        no eve.vs registry entry).
;;                                        atom_alloc leaves this zero.
;;   off 16..19   version_seq    4 B   — atomic i32. Bit 0 = WIP.
;;                                        Writers bump by 2 per commit
;;                                        so bit 0 toggles from 0 → 1
;;                                        (WIP) → 0 (committed).
;;   off 20..23   epoch          4 B   — atomic i32. Monotonic per-atom
;;                                        counter; readers pin this
;;                                        for invariant-F phase 1.
;;                                        Both words sit in block bytes (class (d) under K1): every
;;                                        access goes through ks.vs ks_atomic_load32/store32/cas32,
;;                                        which keep the atomic and translate the keystream domain
;;                                        (U5.1: a raw atomic reads ciphertext after ks_migrate).
;;   off 24..87   current slot  64 B   — seqlock-protected single slot
;;                                        holding the atom's current
;;                                        value's core (EXTCID_CORE).
;;   off 88..91   aux word 0     4 B   — ATOM_AUX0_OFF: the atom's meta map (watches, validator) — written by
;;                                        runtime.vs runtime_atom / program_runtime.vs kamset, read by tally.vs
;;   off 92..95   aux word 1     4 B   — ATOM_AUX1_OFF: the program runtime's mark / init word
;;   off 96..127  (slack)       32 B   — class rounding.
;;
;; Properties the primitive must hold (a gate-test plan):
;;
;;   1. atom_alloc round-trip: alloc an atom with a well-known
;;      64-byte pattern as initial_extcid; atom_deref should copy
;;      those exact 64 bytes back out. version_seq and epoch should
;;      both be 0.
;;   2. Single-threaded CAS: expected == current → atom_cas returns
;;      1, version_seq = 2 (bit 0 clear, bump of 2), payload updated.
;;      expected != current → returns 0, no mutation, version_seq
;;      unchanged.
;;   3. Seqlock-reader correctness: while a writer holds WIP (bit 0
;;      set between the two CAS's), an interleaved atom_deref must
;;      either spin-retry or time out with ok? = 0 — it must NEVER
;;      publish a torn 64-byte read. Drive this with a harness that
;;      interleaves the writer's phase-2 CAS with a reader, using a
;;      harness helper to hold the WIP state.
;;   4. Concurrent CAS correctness: N host threads racing to CAS the
;;      same atom from (some shared-read expected) to (new) must
;;      yield exactly one commit; losers see 0 and the atom's
;;      current_extcid is byte-identical to the winner's new_extcid.
;;      Post-condition: version_seq = 2 (exactly one commit).
;;   5. Repeated swap epoch coherence: after 100 commits, version_seq
;;      = 200 (200 atomic bumps of 2 — note epoch is independent and
;;      not bumped by atom_cas; epoch bumps belong to the wider
;;      swap_and_retry / deftype invocation path).
;;   6. Bounded-retry timeout: drive a permanent-WIP scenario and
;;      assert atom_deref returns 0 after exactly ATOM_DEREF_RETRY_CAP
;;      attempts (2^30; it was 64 until the L04 pinned-read race, see the
;;      cap's comment) — the wedged-writer backstop.
;;
;; Note: The `type_cid` slot is intentionally zero-valued. Once eve.vs
;; defines an ATOM_CID, atom_alloc can grow a type_cid_off parameter
;; and route through alloc_typed_block. Until then, callers that need
;; the type-CID written can do so manually post-alloc.
;;

(ns vs.kernel.wasm.atom {:vs/lang true})

(def body
  '[
     ;; ============================================================
     ;; ATOM block field offsets (relative to atom_off)
     ;; ============================================================

     (wasm/global ATOM_TYPE_CID_OFF   0)
     (wasm/global ATOM_VERSION_OFF    16)
     (wasm/global ATOM_EPOCH_OFF      20)
     (wasm/global ATOM_EXTCID_OFF     24)

     ;; the slot is EXTCID_CORE bytes (extcid.vs); the two aux words follow it
     (wasm/global ATOM_AUX0_OFF       88)    ;; ATOM_EXTCID_OFF + EXTCID_CORE
     (wasm/global ATOM_AUX1_OFF       92)
     (wasm/global ATOM_BLOCK_SIZE     96)    ;; logical size
     (wasm/global ATOM_CLASS_IDX      5)     ;; 128 B class; ATOM uses 96 — 32 B slack
     ;; The digest band inside the slot: EXTCID_SHA_OFF .. +32, the SHA-256 content commitment (extcid.vs, FORMAT.md
     ;; §2.1). atom_cas compares this band only (main's merkle-phase5, plan §7): the digest is the root's identity — the
     ;; remaining bands are addressing (0..21), the version and FLAGS, which describe the same block. A CAS-minted
     ;; slot always carries a genuine content image here (eve.vs slot_store_root); a VAR ROOT's slot may instead
     ;; carry the pending marker (band zero, FLAGS ACTIVE — eve.vs slot_store_root_deferred, Landing C / W2c
     ;; Arm 1), and atom_cas_x resolves the marker in a prepared copy before comparing (_extcid_resolve): a zero
     ;; band is a marker, never a digest.
     (wasm/global ATOM_EXTCID_DIGEST_SIZE 32)

     ;; WIP bit layout — bit 0 of version_seq. Writers set it during
     ;; phase-3 payload overwrite; clearing it requires a successful
     ;; second CAS that bumps version_seq by 2 (keeping bit 0 clear
     ;; in the committed state).
     (wasm/global ATOM_WIP_BIT        1)

     ;; Bounded retry caps — a backstop against a WEDGED writer (one that died holding WIP), never a contention bound.
     ;; ATOM_DEREF_RETRY_CAP was 64 and every spin on a set WIP bit cost one try, so a reader that met a writer inside its 256-B copy
     ;; (a window of tens of nanoseconds, or a descheduled writer's tens of milliseconds) timed out in under a microsecond and answered 0
     ;; with the destination UNWRITTEN. The runtime's readers do not check it -- program_runtime.vs katom_now (rt-atom-peek, the read of every
     ;; swap!, aset and aget), kwrite's derefs, runtime.vs runtime_deref, which documents "atom_deref re-loops internally" -- so the stale bytes
     ;; of the unzeroed class-6 staging block at +16 were read as the atom's value: a version pointer left by an earlier read, possibly a
     ;; reclaimed block (L04 pinned-read race, 2026-10-16; vs/wasm-threads/tests/kernel_direct_pin_retire_threads.py: 1-2 bad reads in
     ;; ~1,500-11,000, 0 of 635,661 once the deref is retried to success). Every retry other than a WIP spin is another thread's committed
     ;; write (lock-free progress), and a WIP spin ends when its writer's copy does, so the cap is 2^30 tries (seconds of spinning).
     (wasm/global ATOM_DEREF_RETRY_CAP 1073741824)
     (wasm/global ATOM_CAS_RETRY_CAP   64)

     ;; ============================================================
     ;; atom_alloc(initial_extcid_off) → atom_off
     ;;
     ;; Allocate a fresh ATOM block in ATOM_CLASS_IDX. Initialize:
     ;;   - version_seq = 0 (no WIP, no commits yet)
     ;;   - epoch       = 0
     ;;   - current slot = EXTCID_CORE (64) B copied from data[initial_extcid_off..]
     ;;
     ;; Does NOT write type_cid — that slot stays zero (eve.vs defines
     ;; no ATOM_CID). TODO: route through
     ;; alloc_typed_block(ATOM_CLASS_IDX, ATOM_CID_OFF_IN_REGISTRY)
     ;; once an ATOM type-def is registered.
     ;;
     ;; Returns the absolute atom_off in $data, or a negative error
     ;; code propagated from alloc_block (<0 = allocation failure).
     ;; ============================================================

     ;; THE PUBLISH REFUSAL (Act 5 Phase 1, tally.vs tally_refuse_transient): an atom's slot is a published place, so the
     ;; value an atom is made with, and every value atom_cas installs, must be no transient's own block (TRANSIENT traps) —
     ;; a transient is published only after persistent!. The value is the slot's INNER_OFFSET (@+16); a slot naming no
     ;; managed block reads no descriptor and passes. kwrite / kcas (program_runtime.vs) and tally_atom_cas reach it here.
     (wasm/defn atom_alloc [initial_extcid_off]
       (wasm/let [atom_off :- :i32 0]
         (wasm/drop (tally_refuse_transient (wasm/i32-load (wasm/+ initial_extcid_off (wasm/global-get EXTCID_INNER_OFF)) :memory data)))
         (wasm/set! atom_off (alloc_block (wasm/global-get ATOM_CLASS_IDX)))
         (wasm/when (wasm/< atom_off 0) (wasm/return atom_off))
         ;; type_cid slot: leave zero. TODO: write ATOM_CID.
         ;; version_seq = 0 — use atomic-store for the publishing
         ;; fence so any concurrent reader that finds this atom via
         ;; a freshly-committed parent sees a well-defined version.
         (ks_atomic_store32 (wasm/+ atom_off (wasm/global-get ATOM_VERSION_OFF))
                         0)
         (ks_atomic_store32 (wasm/+ atom_off (wasm/global-get ATOM_EPOCH_OFF))
                         0)
         ;; Copy the initial 64-B slot into the current slot.
         ;; Plain memory.copy is safe here: no reader can observe the
         ;; atom until atom_alloc returns and the caller publishes
         ;; atom_off through a committed slab ref.
         (wasm/memory-copy (wasm/+ atom_off (wasm/global-get ATOM_EXTCID_OFF))
                        initial_extcid_off
                        (wasm/global-get EXTCID_CORE)
                        :memory data)
         atom_off))

     ;; atom_alloc_root(v) → atom_off — atom_alloc with its first slot written in place (every byte of
     ;; the slot), not copied from a caller's image: the tally's atoms (tally.vs tally_atom_new — a scope atom at every
     ;; scope's open) skip the 64-B image block's alloc and free (L24 R6). <0 on allocation failure.
     ;; Landing C (W2c Arm 1): the slot is written PENDING (eve.vs slot_store_root_deferred — page CID and
     ;; addressing always, SHA band zero): an atom's first value is a var root, and its seal is paid only if
     ;; the root is ever compared, seal-folded or published (atom_cas_x resolves at compare, in a copy).
     (wasm/defn atom_alloc_root [v]
       (wasm/let [atom_off :- :i32 0]
         (wasm/drop (tally_refuse_transient v))   ;; THE PUBLISH REFUSAL (atom_alloc's note)
         (wasm/set! atom_off (alloc_block (wasm/global-get ATOM_CLASS_IDX)))
         (wasm/when (wasm/< atom_off 0) (wasm/return atom_off))
         (ks_atomic_store32 (wasm/+ atom_off (wasm/global-get ATOM_VERSION_OFF)) 0)
         (ks_atomic_store32 (wasm/+ atom_off (wasm/global-get ATOM_EPOCH_OFF)) 0)
         (slot_store_root_deferred (wasm/+ atom_off (wasm/global-get ATOM_EXTCID_OFF)) v)
         atom_off))

     ;; ============================================================
     ;; atom_read_epoch(atom_off) → i32
     ;;
     ;; Atomic-load of the atom's epoch counter. Caller pins this
     ;; value for invariant-F phase 1 (read-register on an epoch).
     ;; This primitive does NOT bump the epoch — that's the caller's
     ;; responsibility via a later atomic-rmw-add.
     ;;
     ;; ============================================================

     (wasm/defn atom_read_epoch [atom_off]
       (ks_atomic_load32 (wasm/+ atom_off (wasm/global-get ATOM_EPOCH_OFF))))

     ;; ============================================================
     ;; atom_deref(atom_off, out_extcid_off) → ok?
     ;;
     ;; Seqlock-protected read. Copies EXTCID_CORE (64) B from the atom's
     ;; current slot to data[out_extcid_off..]. The seqlock
     ;; pattern:
     ;;
     ;;   loop (bounded by ATOM_DEREF_RETRY_CAP):
     ;;     v1 ← atomic-load version_seq
     ;;     if WIP-bit set → retry
     ;;     memory-copy extcid bytes
     ;;     v2 ← atomic-load version_seq
     ;;     if v1 == v2 → return 1 (consistent snapshot)
     ;;     else → retry (writer commit landed under us)
     ;;
     ;; Returns 1 on success, 0 on bounded-retry timeout (caller
     ;; should back off or escalate). The 64 B at out_extcid_off
     ;; is only guaranteed stable on success; on timeout the
     ;; contents are undefined.
     ;; ============================================================

     (wasm/defn atom_deref [atom_off out_extcid_off]
       (wasm/let [ver_ptr :- :i32 (wasm/+ atom_off (wasm/global-get ATOM_VERSION_OFF))
               src    :- :i32 (wasm/+ atom_off (wasm/global-get ATOM_EXTCID_OFF))
               v1     :- :i32 0
               v2     :- :i32 0
               tries  :- :i32 0]
         (wasm/block done
           (wasm/loop retry
             (wasm/br-if done (wasm/>=u tries (wasm/global-get ATOM_DEREF_RETRY_CAP)))
             (wasm/set! tries (wasm/+ tries 1))
             (wasm/set! v1 (ks_atomic_load32 ver_ptr))
             ;; WIP? spin-retry (without busy-looping — we bump tries).
             (wasm/when (wasm/bit-and v1 (wasm/global-get ATOM_WIP_BIT))
               (wasm/br retry))
             ;; Copy the 64-B slot directly to caller's destination
             ;; in $data. No scratch, no intermediate buffer.
             (wasm/memory-copy out_extcid_off src
                            (wasm/global-get EXTCID_CORE)
                            :memory data)
             (wasm/set! v2 (ks_atomic_load32 ver_ptr))
             ;; Consistent iff version unchanged across the copy.
             (wasm/when (wasm/= v1 v2) (wasm/return 1))
             (wasm/br retry)))
         0))

     ;; ============================================================
     ;; atom_cas(atom_off, expected_extcid_off, new_extcid_off) → committed?
     ;;
     ;; Compare-and-swap over the atom's seqlocked payload:
     ;;
     ;;   1. Read version_seq. Bail if WIP (another writer owns it).
     ;;   2. Compare the current ExtCID's digest band against the
     ;;      expected one (bytes 32..63 — the SHA-256 content
     ;;      commitment). An equal-but-rebuilt root, same content
     ;;      under a different minting, is the same root to CAS;
     ;;      on commit the full 64 B slot is overwritten anyway.
     ;;   3. CAS version_seq (v) → (v | WIP_BIT). If CAS fails,
     ;;      someone else won the race; return 0.
     ;;   4. Overwrite the current slot with the 64 B at new_extcid_off
     ;;      via direct memory-copy (we hold WIP exclusively).
     ;;   5. CAS version_seq (v | WIP_BIT) → (v + 2). The +2 keeps
     ;;      bit 0 clear (committed state). This CAS MUST succeed —
     ;;      we hold WIP and no other writer can have changed it.
     ;;      On the pathological case where it doesn't (memory
     ;;      corruption), we return 0 rather than leaving WIP stuck.
     ;;
     ;; Returns 1 on commit, 0 on:
     ;;   - another writer holds WIP,
     ;;   - the expected digest doesn't match current,
     ;;   - the WIP-acquire CAS loses the race,
     ;;   - (pathological) the WIP-release CAS fails.
     ;;
     ;; The digest-band compare is intentionally scalar here (32
     ;; bytes). A SIMD-accelerated variant is a future drop-in —
     ;; measured by the ExtCID-equality benchmark before replacement.
     ;; ============================================================

     ;; extcid_digest_equal(a_off, b_off) → 1 if the two ExtCIDs'
     ;; 32-byte digest bands (bytes 32..63 of each: EXTCID_SHA_OFF) match, else 0.
     ;; Scalar byte-by-byte compare against $data. This is the CAS
     ;; identity check: the digest is the content commitment, so two
     ;; ExtCIDs differing only outside the band name the same root.
     (wasm/defn- extcid_digest_equal [a_off b_off]
       (wasm/let [i :- :i32 0
               ba :- :i32 0
               bb :- :i32 0]
         (wasm/block diff
           (wasm/loop scan
             (wasm/br-if diff (wasm/>=u i (wasm/global-get ATOM_EXTCID_DIGEST_SIZE)))
             (wasm/set! ba (wasm/i32-load8-u (wasm/+ (wasm/+ a_off (wasm/global-get EXTCID_SHA_OFF)) i) :memory data))
             (wasm/set! bb (wasm/i32-load8-u (wasm/+ (wasm/+ b_off (wasm/global-get EXTCID_SHA_OFF)) i) :memory data))
             (wasm/when (wasm/not= ba bb) (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br scan)))
         1))

     ;; extcid_addr_equal(a_off, b_off) -> 1 if the two ExtCIDs' ADDRESSING bands (bytes 0..21: page CID +
     ;; INNER_OFFSET, atom.vs layout note) match byte-for-byte, else 0. Identity, not content (D75 E2).
     ;; Three words, the last over bytes 14..21, so no byte past the band is read. A slot torn by a writer answers what
     ;; the byte walk could answer; the version CAS that follows decides, as before.
     (wasm/defn- extcid_addr_equal [a_off b_off]
       (wasm/when (wasm/not= (wasm/i64-load a_off :memory data) (wasm/i64-load b_off :memory data)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i64-load (wasm/+ a_off 8) :memory data) (wasm/i64-load (wasm/+ b_off 8) :memory data))
         (wasm/return 0))
       (wasm/= (wasm/i64-load (wasm/+ a_off 14) :memory data) (wasm/i64-load (wasm/+ b_off 14) :memory data)))

     ;; _extcid_resolve(slot) — prepare a slot COPY for a digest compare (Landing C, W2c Arm 1): if the
     ;; copy's SHA band is the pending marker (all zero) and its FLAGS carry ACTIVE, compute the child's
     ;; image into the copy via eve_child_image (counted by eve_seal_count, as a reader's computation is).
     ;; A resolved band — or a zero band on a slot that is not ACTIVE — is left exactly as it stands. The
     ;; slot resolved is always a scratch copy, never an installed slot: a bare in-place resolve outside
     ;; WIP could interleave with another writer's Phase 4 and stamp the old value's image onto the new
     ;; slot. It never faults (a CAS runs under no page-fault guard): a child whose digest needs a page this
     ;; slab does not hold (eve.vs THE SEAL MISS) leaves the band zero.
     (wasm/defn- _extcid_resolve {:return :none} [slot]
       (wasm/let [i :- :i32 0
               z :- :i32 1]
         (wasm/when (wasm/zero? (wasm/bit-and (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                              (wasm/global-get EXTCID_F_ACTIVE)))
           (wasm/return))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i (wasm/global-get ATOM_EXTCID_DIGEST_SIZE)))
             (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ (wasm/+ slot (wasm/global-get EXTCID_SHA_OFF)) i) :memory data) 0)
               (wasm/set! z 0)
               (wasm/br d))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/when (wasm/= z 1)
           (wasm/drop (eve_child_image slot (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_INNER_OFF)) :memory data))))))

     ;; atom_cas_id(atom_off, expected, new, out) -> committed? (D75 E2): atom_cas_x's phases with Phase 2
     ;; comparing the ADDRESSING band instead of the digest band, so an equal-but-not-identical expected block
     ;; loses. The displaced report is E1's, so the caller gets displaced-drop accounting for free.
     (wasm/defn atom_cas_id [atom_off expected_extcid_off new_extcid_off out_extcid_off]
       (wasm/let [ver_ptr    :- :i32 (wasm/+ atom_off (wasm/global-get ATOM_VERSION_OFF))
               cur_extcid :- :i32 (wasm/+ atom_off (wasm/global-get ATOM_EXTCID_OFF))
               v          :- :i32 0
               wip        :- :i32 0
               prev       :- :i32 0
               commit     :- :i32 0]
         (wasm/drop (tally_refuse_transient (wasm/i32-load (wasm/+ new_extcid_off (wasm/global-get EXTCID_INNER_OFF)) :memory data)))
         (wasm/set! v (ks_atomic_load32 ver_ptr))
         (wasm/when (wasm/bit-and v (wasm/global-get ATOM_WIP_BIT)) (wasm/return 0))
         (wasm/when (wasm/zero? (extcid_addr_equal cur_extcid expected_extcid_off))
           (wasm/return 0))
         (wasm/set! wip (wasm/bit-or v (wasm/global-get ATOM_WIP_BIT)))
         (wasm/set! prev (ks_atomic_cas32 ver_ptr v wip))
         (wasm/when (wasm/not= prev v) (wasm/return 0))
         (wasm/when (wasm/not= out_extcid_off 0)
           (wasm/memory-copy out_extcid_off cur_extcid
                          (wasm/global-get EXTCID_CORE)
                          :memory data))
         (wasm/memory-copy cur_extcid new_extcid_off
                        (wasm/global-get EXTCID_CORE)
                        :memory data)
         (wasm/set! commit (wasm/+ v 2))
         (wasm/set! prev (ks_atomic_cas32 ver_ptr wip commit))
         (wasm/when (wasm/not= prev wip) (wasm/return 0))
         1))

     ;; atom_cas_x(atom_off, expected, new, out) -> committed? (D57 E1): atom_cas's phases, except that after
     ;; Phase 3 (WIP acquired, this writer exclusive) and BEFORE Phase 4 overwrites the slot, the slot's current
     ;; 64 B are copied to `out` -- the DISPLACED version, read under WIP. Callers release the word at out+16 on a
     ;; win, never their expected block. out 0 = no report wanted. On a 0 answer `out` is meaningless (S1).
     (wasm/defn atom_cas_x [atom_off expected_extcid_off new_extcid_off out_extcid_off]
       (wasm/let [ver_ptr    :- :i32 (wasm/+ atom_off (wasm/global-get ATOM_VERSION_OFF))
               cur_extcid :- :i32 (wasm/+ atom_off (wasm/global-get ATOM_EXTCID_OFF))
               v          :- :i32 0
               wip        :- :i32 0
               prev       :- :i32 0
               commit     :- :i32 0
               cs         :- :i32 0
               es         :- :i32 0
               tries      :- :i32 0
               ok         :- :i32 0
               eq         :- :i32 0]
         ;; THE PUBLISH REFUSAL (atom_alloc's note): the value this CAS would install, if it is TRANSIENT, traps
         (wasm/drop (tally_refuse_transient (wasm/i32-load (wasm/+ new_extcid_off (wasm/global-get EXTCID_INNER_OFF)) :memory data)))
         ;; Phase 1+2 (Landing C, W2c Arm 1 shape (a)): the digest compare runs on PREPARED COPIES, never
         ;; on the installed slot. A var root may be PENDING (eve.vs slot_store_root_deferred: FLAGS
         ;; ACTIVE, SHA band zero), and a zero band is a marker, never a digest — two different pending
         ;; values both carry zero bands and must never compare equal (the D57-class hole). So: copy the
         ;; current slot under the version protocol atom_deref already uses (copy, then re-read
         ;; version_seq; a copy that straddles a commit is discarded — the bounded cap is a wedged
         ;; writer, and the CAS bails as a lost CAS does today), copy the expected slot beside it,
         ;; resolve a zero band in EITHER copy via _extcid_resolve, and compare the copies with the
         ;; unchanged extcid_digest_equal. Two threads resolving the same pending root compute the same
         ;; bytes into their own copies; the installed slot is never written by a reader. The copies live in
         ;; THIS THREAD's ATOM SCRATCH (thread_word.vs thw_atom_scratch; rule 12): each is written whole by
         ;; the memory-copy below before _extcid_resolve or the compare reads it, and nothing between the
         ;; copy and the compare runs a CAS on this thread (_extcid_resolve computes an image; no serve, no
         ;; program code), so no reentry rewrites them. MEASURED before (pair 9556c54e, a compiled program,
         ;; 20,000 calls): `swap!`'s CAS allocated five class-4 blocks a call, these two among them.
         (wasm/set! cs (thw_atom_scratch))   ;; the prepared copy of the current slot @0
         (wasm/when (wasm/< cs 0) (wasm/return 0))
         (wasm/set! es (wasm/+ cs 64))       ;; the prepared copy of the expected slot @64
         (wasm/block vdone
           (wasm/loop vloop
             (wasm/br-if vdone (wasm/>=u tries (wasm/global-get ATOM_DEREF_RETRY_CAP)))
             (wasm/set! tries (wasm/+ tries 1))
             (wasm/set! v (ks_atomic_load32 ver_ptr))
             (wasm/when (wasm/bit-and v (wasm/global-get ATOM_WIP_BIT)) (wasm/br vloop))
             (wasm/memory-copy cs cur_extcid
                            (wasm/global-get EXTCID_CORE)
                            :memory data)
             (wasm/when (wasm/= v (ks_atomic_load32 ver_ptr))
               (wasm/set! ok 1)
               (wasm/br vdone))
             (wasm/br vloop)))
         (wasm/when (wasm/zero? ok) (wasm/return 0))   ;; the scratch is the thread's: nothing to free
         (wasm/memory-copy es expected_extcid_off
                        (wasm/global-get EXTCID_CORE)
                        :memory data)
         (_extcid_resolve cs)
         (_extcid_resolve es)
         ;; THE SEAL MISS (eve.vs): a band still zero is a value no digest can be made of here — a child's page is not in
         ;; this slab, and a CAS runs under no guard that could fetch it. The digests then say nothing and the BLOCK
         ;; decides, by the addressing band, as atom_cas_id. Every caller is a retry loop that expects the block it just
         ;; read (a registry, an atom's or a var's metadata, a namespace, a lazy seq's state: compare-and-set! itself is
         ;; atom_cas_id's), which IS the block installed until another writer wins, so the loop ends; an equal value built
         ;; apart loses once and is read again. (nil's image is 32 zero bytes too, and its address: nil meets nil.)
         ;; Before (2026-12-25) both bands were digests over 32 zero bytes, and a value that differed only under the
         ;; missing page passed for the one expected: a write lost.
         (wasm/if (wasm/bit-or (_sha32_zero cs) (_sha32_zero es))
           (wasm/set! eq (extcid_addr_equal cs es))
           (wasm/set! eq (extcid_digest_equal cs es)))
         (wasm/when (wasm/zero? eq) (wasm/return 0))
         ;; Phase 3: acquire WIP via CAS v → v | WIP_BIT. The CAS is also shape (a)'s re-verification
         ;; before Phase 4: it lands only if version_seq is still the validated v — if it moved, the CAS
         ;; loses and the caller retries, exactly as a lost CAS does today.
         (wasm/set! wip (wasm/bit-or v (wasm/global-get ATOM_WIP_BIT)))
         (wasm/set! prev (ks_atomic_cas32 ver_ptr v wip))
         (wasm/when (wasm/not= prev v) (wasm/return 0))
         ;; Phase 3.5 (D57 E1): the displaced slot, copied out under WIP before Phase 4 overwrites it.
         (wasm/when (wasm/not= out_extcid_off 0)
           (wasm/memory-copy out_extcid_off cur_extcid
                          (wasm/global-get EXTCID_CORE)
                          :memory data))
         ;; Phase 4: we own WIP — overwrite the 64-byte slot.
         ;; Concurrent readers will either see v (pre-WIP, copy-then-
         ;; check fails → retry) or v|WIP (skip copy, retry). No
         ;; reader publishes a torn snapshot.
         (wasm/memory-copy cur_extcid new_extcid_off
                        (wasm/global-get EXTCID_CORE)
                        :memory data)
         ;; Phase 5: release WIP + bump by 2 via CAS (v|WIP) → (v+2).
         (wasm/set! commit (wasm/+ v 2))
         (wasm/set! prev (ks_atomic_cas32 ver_ptr wip commit))
         ;; We held WIP exclusively, so the CAS must land. If it
         ;; doesn't, something external corrupted version_seq; return 0
         ;; rather than leaving WIP stuck. Caller's retry loop picks it
         ;; up; swap_and_retry bounds the retry count.
         (wasm/when (wasm/not= prev wip) (wasm/return 0))
         1))

     ;; atom_cas keeps its signature (D57 E1): a thin wrapper over atom_cas_x with no displaced report (out 0).
     (wasm/defn atom_cas [atom_off expected_extcid_off new_extcid_off]
       (atom_cas_x atom_off expected_extcid_off new_extcid_off 0))

     ;; ============================================================
     ;; Exports — public atom surface.
     ;;
     ;; atom_alloc / atom_deref / atom_cas / atom_read_epoch are the
     ;; four primitives every higher tier uses; swap_and_retry lives
     ;; in helpers.vs (it wraps atom_cas in a bounded retry loop).
     ;; ============================================================
   ])
