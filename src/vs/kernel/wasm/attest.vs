;; attest.vs — THE ATTESTATION: the one writer of a record's attested band, the one writer of an atom root's stamp, and
;; the readers a gate and a second process use (aegis/docs/extcid-v3/FORMAT.md §2.2, §2.5, §2.6; IMPL-PLAN.md §5 A2).
;;
;; Every offset, width and bit below is extcid.vs's name (invariant A); this file writes no layout number. It keeps no
;; global and no side record: the only state it writes is the block's own header (bytes 24..27, 64..223), and the only
;; memory it allocates is call-local — a 32-B digest block in seal_block_attested and eve_seal_verify, a digest block and
;; a stream state in eve_block_adopt_record — freed before return (rule 12).
;;
;; THE TWO WRITERS (invariant I: each extension field has exactly one writer in the kernel).
;;   seal_block_attested — a RECORD (invariant G: the record paths' values): EPOCH ‖ SPEC_ID ‖ GROUP_ROOT ‖
;;     PRINCIPAL_COMMIT ‖ EVALUATOR, the 128 attested bytes, then the seal over image ‖ band (§2.6, invariant H: a
;;     record's digest includes who, when and under which spec it was written). eve.vs _seal_sha0 hashes the band (A1's
;;     contract, STATUS 2026-10-23 8:35 PM ET §2) and never writes EXT, ATTESTED, a HAS bit or bytes 64..255, so what
;;     this file sets survives every later seal.
;;     Its band is written by _ats_band alone, which a RECORD ADOPTED off the wire uses too (eve_block_adopt_record:
;;     eve.net.route kind 4, image ‖ band — the band written into the rebuilt block before its re-seal, which must give
;;     the record's key).
;;   root_stamp — an ATOM ROOT: EPOCH, SPEC_ID, EVALUATOR, PREV_ROOT. Outside the digest (invariant F, H): a root's SHA
;;     is the pure identity of the state, so a stamped root is `=` to its unstamped twin and its CAS key is unchanged.
;; Both refuse anything but a map or a vector root (eve.vs _seq_root_kind): an interior HAMT or vector node, a scalar,
;; a list never carries EXT (invariant G — a value's identity never depends on when or by whom a different block was
;; written). Each claims the header with one atomic read-modify-write of FLAGS before it writes a band, so two racing
;; writers cannot both write it, and a refused call changes nothing.
;;
;; THE READERS. eve_hdr_ext copies the extension (64..255) out; eve_hdr_flags reads FLAGS; eve_seal_verify recomputes
;; the digest (eve.vs _seal_sha0, ATTESTED honored) and compares it with the SHA in the header — what a gate or a second
;; process that adopted the pages runs before it trusts a record's band.
;;
;; Spliced LAST into kernel.vs (after extcid.vs), so every existing function and global keeps its index; what this file
;; adds is added at its end (_ats_band, called from seal_block_attested above it, included).

(ns vs.kernel.wasm.attest {:vs/lang true})

(def body
  '[
     ;; _ats_fl(b) → the address of b's own FLAGS word
     (wasm/defn- _ats_fl [b]
       (wasm/+ b (wasm/global-get EXTCID_FLAGS_OFF)))

     ;; _ats_claim(b, set_bits, refuse_bits) → 1 when FLAGS had none of refuse_bits and set_bits are now OR-ed in (one
     ;; CAS; a concurrent change of another bit — a seal's SEQ bits — retries), 0 when a refuse bit was already set
     ;; (FLAGS untouched)
     ;; IN THE PLAINTEXT DOMAIN (lane M struct-defect, 2026-11-16): FLAGS lies inside a block — class (d) of ks.vs,
     ;; keystream-translated under ks_enable — and seal_block and every other reader take it with a lowered load, so
     ;; the claim's load and CAS go through ks.vs ks_atomic_load32 / ks_atomic_cas32 (as eve.vs _seal_bits_store's do).
     ;; MEASURED before, with raw atomics, on kernel.wasm 950b8a43… under ks_enable
     ;; (docs/vs-flat-analysis/spikes/struct-defect/probes/ksattest.py, 24 records and 24 roots): FLAGS as
     ;; seal_block_attested claims them 0 of 24 and as root_stamp claims them 0 of 24 (a bit OR-ed into ciphertext
     ;; reads back set only where the keystream's bit is 0), refusals of fresh blocks (-1: the ciphertext's EXT /
     ;; ATTESTED bit read as set), and two equal vectors attested in two epochs sealed ALIKE in 11 of 24 — the band
     ;; left out of the digest (invariant H). With the keystream off, 24 of 24 each.
     (wasm/defn- _ats_claim [b set_bits refuse_bits]
       (wasm/let [fl :- :i32 0]
         (wasm/block done
           (wasm/loop again
             (wasm/set! fl (ks_atomic_load32 (_ats_fl b)))
             (wasm/when (wasm/bit-and fl refuse_bits) (wasm/return 0))
             (wasm/br-if done (wasm/= (ks_atomic_cas32 (_ats_fl b) fl (wasm/bit-or fl set_bits)) fl))
             (wasm/br again)))
         1))

     ;; seal_block_attested(block, ctx, has_mask) — R-A2.1. ctx: the 128 attested bytes in the caller's memory, in header
     ;; order (EPOCH ‖ SPEC_ID ‖ GROUP_ROOT ‖ PRINCIPAL_COMMIT ‖ EVALUATOR; an absent field's band zero). has_mask: the
     ;; HAS bits of the optional fields (HAS_GROUP, HAS_PRINCIPAL); HAS_EPOCH and HAS_SPEC_ID are always set. Copies ctx
     ;; to EXTCID_ATTEST_OFF, sets EXT | ATTESTED | HAS_EPOCH | HAS_SPEC_ID | has_mask, writes SHA-256(image ‖ ctx).
     ;; THE DIGEST COMES FIRST, into a call-local block, the header is claimed after: the seal can meet THE SEAL MISS (eve.vs)
     ;; and throw THE PAGE FAULT, whose guard runs the whole call again. Before (2026-12-25) the header was claimed, then
     ;; sealed: read in the source, a second run would find EXT set and answer -1 over a block without its seal; MEASURED,
     ;; a miss one node down was not seen at all: 0, over the digest of 32 zero bytes (seal_pending_miss_test.vs).
     ;; A RECORD IS ATTESTED BY ITS WRITER BEFORE ANOTHER THREAD IS HANDED IT: a pending seal of the same block running on
     ;; another thread reads FLAGS before this claim and may store the digest without the band after it (as before).
     ;;   0 sealed
     ;;  -1 the block already carries an extension (ATTESTED, or a root's stamp — invariant H), nothing changed
     ;;  -2 not a map or vector root, or a block _blk_payload cannot size, nothing changed
     ;;  -3 has_mask holds a bit outside HAS_EPOCH | HAS_SPEC_ID | HAS_GROUP | HAS_PRINCIPAL, nothing changed
     ;;  -4 the 32-B digest block cannot be allocated, nothing changed
     (wasm/defn seal_block_attested [block ctx has_mask]
       (wasm/let [may :- :i32 (wasm/bit-or (wasm/bit-or (wasm/global-get EXTCID_F_HAS_EPOCH) (wasm/global-get EXTCID_F_HAS_SPEC_ID))
                                           (wasm/bit-or (wasm/global-get EXTCID_F_HAS_GROUP) (wasm/global-get EXTCID_F_HAS_PRINCIPAL)))
               p :- :i32 0
               d :- :i32 0]
         (wasm/when (wasm/bit-and has_mask (wasm/bit-xor may -1)) (wasm/return -3))
         (wasm/when (wasm/zero? (_seq_root_kind block)) (wasm/return -2))
         (wasm/set! p (_blk_payload block))
         (wasm/when (wasm/< p 0) (wasm/return -2))
         (wasm/when (wasm/bit-and (eve_hdr_flags block) (wasm/global-get EXTCID_F_EXT)) (wasm/return -1))
         (wasm/block done
           (wasm/loop again
             (wasm/set! d (rt_alloc_manual (size_to_class (wasm/global-get EXTCID_SHA_SIZE))))
             (wasm/when (wasm/< d 0) (wasm/return -4))
             (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
             (wasm/global-set ThreadUnsafe_EVE_SEAL_BITS 0)
             (_seal_sha0 block p d ctx)
             (wasm/br-if done (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_SER_MISS)))
             (wasm/drop (free_block_off d))
             (wasm/drop (_ser_miss_serve))
             (wasm/br again)))
         (wasm/when (wasm/zero? (_ats_band block ctx has_mask))
           (wasm/drop (free_block_off d))
           (wasm/return -1))
         (wasm/set! p (wasm/+ block (wasm/global-get EXTCID_SHA_OFF)))
         (wasm/i64-store (wasm/+ p 8) (wasm/i64-load (wasm/+ d 8) :memory data) :memory data)
         (wasm/i64-store (wasm/+ p 16) (wasm/i64-load (wasm/+ d 16) :memory data) :memory data)
         (wasm/i64-store (wasm/+ p 24) (wasm/i64-load (wasm/+ d 24) :memory data) :memory data)
         (ks_atomic_store64 p (wasm/i64-load d :memory data))   ;; word 0 last, as eve.vs _sst_seal_publish
         (_seal_bits_store block)
         (wasm/drop (free_block_off d))
         0))

     ;; root_stamp(block, prev, epoch, spec_id, evaluator) — R-A2.2. Writes EPOCH (epoch little-endian in its low half,
     ;; the high half 0), SPEC_ID (EXTCID_SPEC_ID_SIZE bytes at spec_id), EVALUATOR (EXTCID_EVALUATOR_SIZE bytes at
     ;; evaluator) and PREV_ROOT (EXTCID_PREV_ROOT_SIZE bytes at prev — the root this transition replaced, old_key; 0 at
     ;; genesis writes the field's value, zero); sets EXT | HAS_EPOCH | HAS_SPEC_ID | HAS_PREV. Never touches the SHA or
     ;; a seal bit, so the root's digest — the atom's CAS key — is unchanged (invariant F). A root stamped again (the
     ;; same block the root of a later transition) takes the later transition's fields.
     ;;   0 stamped
     ;;  -1 the block is ATTESTED (a record: its band is in its digest), nothing changed
     ;;  -2 not a map or vector root, nothing changed
     (wasm/defn root_stamp [block :- :i32 prev :- :i32 epoch :- :i64 spec_id :- :i32 evaluator :- :i32]
       (wasm/let [e :- :i32 (wasm/+ block (wasm/global-get EXTCID_EPOCH_OFF))]
         (wasm/when (wasm/zero? (_seq_root_kind block)) (wasm/return -2))
         (wasm/when (wasm/zero? (_ats_claim block
                                            (wasm/bit-or (wasm/bit-or (wasm/global-get EXTCID_F_EXT) (wasm/global-get EXTCID_F_HAS_EPOCH))
                                                         (wasm/bit-or (wasm/global-get EXTCID_F_HAS_SPEC_ID) (wasm/global-get EXTCID_F_HAS_PREV)))
                                            (wasm/global-get EXTCID_F_ATTESTED)))
           (wasm/return -1))
         (wasm/i64-store e epoch :memory data)
         (wasm/i64-store (wasm/+ e (wasm/shr-u (wasm/global-get EXTCID_EPOCH_SIZE) 1)) 0N :memory data)
         (wasm/memory-copy (wasm/+ block (wasm/global-get EXTCID_SPEC_ID_OFF)) spec_id (wasm/global-get EXTCID_SPEC_ID_SIZE)
                           :memory data)
         (wasm/memory-copy (wasm/+ block (wasm/global-get EXTCID_EVALUATOR_OFF)) evaluator (wasm/global-get EXTCID_EVALUATOR_SIZE)
                           :memory data)
         (wasm/if prev
           (wasm/memory-copy (wasm/+ block (wasm/global-get EXTCID_PREV_ROOT_OFF)) prev (wasm/global-get EXTCID_PREV_ROOT_SIZE)
                             :memory data)
           (wasm/memory-fill (wasm/+ block (wasm/global-get EXTCID_PREV_ROOT_OFF)) 0 (wasm/global-get EXTCID_PREV_ROOT_SIZE)
                             :memory data))
         0))

     ;; eve_hdr_ext(block, dst) — R-A2.3: the own header's extension, bytes EXTCID_EXT_OFF..EXTCID_OWN, copied to dst;
     ;; answers 1 when FLAGS.EXT is set (the bytes are meaningful), 0 when it is clear
     (wasm/defn eve_hdr_ext [block dst]
       (wasm/memory-copy dst (wasm/+ block (wasm/global-get EXTCID_EXT_OFF))
                         (wasm/- (wasm/global-get EXTCID_OWN) (wasm/global-get EXTCID_EXT_OFF))
                         :memory data)
       (wasm/not= (wasm/bit-and (eve_hdr_flags block) (wasm/global-get EXTCID_F_EXT)) 0))

     ;; eve_hdr_flags(block) — R-A2.3: the own FLAGS u32, in the plaintext domain (ks.vs ks_atomic_load32: MEASURED
     ;; before, a raw atomic-load answered the ciphertext word under ks_enable — 0 of 24 equal to the FLAGS a lowered
     ;; load reads)
     (wasm/defn eve_hdr_flags [block]
       (ks_atomic_load32 (_ats_fl block)))

     ;; eve_seal_verify(block) — R-A2.3: 1 iff the digest recomputed now (eve.vs _seal_sha0: the image, ‖ the attested
     ;; band when ATTESTED) equals the SHA in block's header; 0 when it does not; -2 for a block _blk_payload cannot size;
     ;; -4 when the 32-B digest block cannot be allocated. Writes nothing in block but a pending block's seal. THE SEAL
     ;; MISS (eve.vs) is served, the seal's and the check's own: it throws THE PAGE FAULT, holding nothing
     ;; (program_runtime.vs pg_seal_verify). A block whose SHA reads zero after its seal (one on a page written before
     ;; it was sealed) names no digest to check: 0.
     (wasm/defn eve_seal_verify [block]
       (wasm/let [p :- :i32 (_blk_payload block)
               d :- :i32 0
               i :- :i32 0
               r :- :i32 1]
         (wasm/when (wasm/< p 0) (wasm/return -2))
         (wasm/drop (eve_seal_now block))   ;; P5: a pending block is sealed first (eve.vs THE PENDING COLLECTION SEAL)
         (wasm/block sound
           (wasm/loop again
             (wasm/set! d (rt_alloc_manual (size_to_class (wasm/global-get EXTCID_SHA_SIZE))))
             (wasm/when (wasm/< d 0) (wasm/return -4))
             (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
             (_seal_sha0 block p d 0)
             (wasm/br-if sound (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_SER_MISS)))
             (wasm/drop (free_block_off d))
             (wasm/drop (_ser_miss_serve))
             (wasm/br again)))
         (wasm/block done
           (wasm/loop next
             (wasm/br-if done (wasm/>=u i (wasm/global-get EXTCID_SHA_SIZE)))
             (wasm/when (wasm/not= (wasm/i64-load (wasm/+ d i) :memory data)
                                   (wasm/i64-load (wasm/+ (wasm/+ block (wasm/global-get EXTCID_SHA_OFF)) i) :memory data))
               (wasm/set! r 0)
               (wasm/br done))
             (wasm/set! i (wasm/+ i 8))
             (wasm/br next)))
         (wasm/drop (free_block_off d))
         r))

     ;; _ats_band(block, ctx, has_mask) — THE ONE WRITER of a record's band (invariant I): claims the header — FLAGS
     ;; given EXT | ATTESTED | HAS_EPOCH | HAS_SPEC_ID | has_mask, refused when EXT is already set — and copies the
     ;; EXTCID_ATTEST_SIZE bytes at ctx to EXTCID_ATTEST_OFF. 1 written; 0 refused, nothing changed. Its two callers seal
     ;; it: seal_block_attested (its digest made before the claim), and _ats_adopt_band (eve.vs _adopt_coll's re-seal of a record adopted).
     (wasm/defn- _ats_band [block ctx has_mask]
       (wasm/when (wasm/zero? (_ats_claim block
                                          (wasm/bit-or (wasm/bit-or (wasm/global-get EXTCID_F_EXT) (wasm/global-get EXTCID_F_ATTESTED))
                                                       (wasm/bit-or has_mask
                                                                    (wasm/bit-or (wasm/global-get EXTCID_F_HAS_EPOCH)
                                                                                 (wasm/global-get EXTCID_F_HAS_SPEC_ID))))
                                          (wasm/global-get EXTCID_F_EXT)))
         (wasm/return 0))
       (wasm/memory-copy (wasm/+ block (wasm/global-get EXTCID_ATTEST_OFF)) ctx (wasm/global-get EXTCID_ATTEST_SIZE)
                         :memory data)
       1)

     ;; _ats_nz(p, n) → 1 iff any of the n bytes at p (n a multiple of 8) is not zero: an attested field is present
     (wasm/defn- _ats_nz [p n]
       (wasm/let [i :- :i32 0]
         (wasm/block done
           (wasm/loop next
             (wasm/br-if done (wasm/>=u i n))
             (wasm/when (wasm/not= (wasm/i64-load (wasm/+ p i) :memory data) 0N) (wasm/return 1))
             (wasm/set! i (wasm/+ i 8))
             (wasm/br next)))
         0))

     ;; _ats_adopt_band(b, band) — a RECORD ADOPTED (eve.vs _adopt_coll, for eve_block_adopt_record, before the rebuilt
     ;; block's re-seal): the EXTCID_ATTEST_SIZE bytes at band written into b by _ats_band, HAS_GROUP / HAS_PRINCIPAL set
     ;; where those fields are not zero (seal_block_attested's rule: an absent field's band is zero). 1 written; 0 when
     ;; b is not a map or vector root (invariant G) or already carries an extension, nothing written.
     (wasm/defn- _ats_adopt_band [b band]
       (wasm/let [m :- :i32 0]
         (wasm/when (wasm/zero? (_seq_root_kind b)) (wasm/return 0))
         (wasm/when (_ats_nz (wasm/+ band (wasm/- (wasm/global-get EXTCID_GROUP_OFF) (wasm/global-get EXTCID_ATTEST_OFF)))
                             (wasm/global-get EXTCID_GROUP_SIZE))
           (wasm/set! m (wasm/global-get EXTCID_F_HAS_GROUP)))
         (wasm/when (_ats_nz (wasm/+ band (wasm/- (wasm/global-get EXTCID_PRINCIPAL_OFF) (wasm/global-get EXTCID_ATTEST_OFF)))
                             (wasm/global-get EXTCID_PRINCIPAL_SIZE))
           (wasm/set! m (wasm/bit-or m (wasm/global-get EXTCID_F_HAS_PRINCIPAL))))
         (_ats_band b band m)))

     ;; eve_block_adopt_record(src, len, band, key) — a RECORD off the wire (eve.net.route kind 4: image ‖ band, its seal
     ;; SHA-256(image ‖ band), FORMAT.md §2.6): the offset of the block adopted under the 32-byte key at key from the
     ;; len-byte WIRE IMAGE at src and the EXTCID_ATTEST_SIZE attested bytes at band, or a negative as eve_block_adopt's
     ;; (-2 image ‖ band does not hash to the key — a band edited is refused by its seal; -6 a value image or an image
     ;; that is not a map or vector root, which is never a record). A key already adopted answers its block. The digest
     ;; is one stream over image ‖ band in call-local blocks, freed before return (rule 12); the block is rebuilt by
     ;; eve.vs _adopt_coll, whose re-seal hashes the band it was given (_seal_sha0, ATTESTED honored) and must be the
     ;; digest — so the block registered is one whose image and band are the ones adopted. A map root's key may name
     ;; it a SET root (the digest XOR 0xEE…, WIRE.md §7), as for eve_block_adopt.
     (wasm/defn eve_block_adopt_record [src len band key]
       (wasm/let [b :- :i32 (_st_find key)
               d :- :i32 0
               w :- :i32 0
               r :- :i32 0
               setp :- :i32 0]
         (wasm/when b (wasm/return b))
         (wasm/when (wasm/zero? len) (wasm/return -6))
         (wasm/when (_val_image_kind src len) (wasm/return -6))
         (wasm/set! d (rt_alloc_manual (size_to_class (wasm/global-get EXTCID_SHA_SIZE))))
         (wasm/when (wasm/< d 0) (wasm/return -1))
         (wasm/set! w (rt_alloc_manual (size_to_class (wasm/global-get SER_W_SHA))))
         (wasm/when (wasm/< w 0)
           (wasm/drop (free_block_off d))
           (wasm/return -1))
         (sha256_stream_init w)
         (sha256_stream_update w src len)
         (sha256_stream_update w band (wasm/global-get EXTCID_ATTEST_SIZE))
         (sha256_stream_final w d)
         (wasm/drop (free_block_off w))
         (wasm/set! r (_sha32_eqx d key 0N))
         (wasm/when (wasm/zero? r)
           (wasm/when (wasm/= (wasm/i32-load8-u src :memory data) (wasm/global-get T_MAP))
             (wasm/when (_sha32_eqx d key -1229782938247303442N)
               (wasm/set! setp 1)
               (wasm/set! r 1))))
         (wasm/when (wasm/zero? r)
           (wasm/drop (free_block_off d))
           (wasm/return -2))
         (wasm/set! r (_adopt_coll src len key d setp band))
         (wasm/drop (free_block_off d))
         r))
     ])
