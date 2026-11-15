;; extcid.vs — THE ExtCID v3 LAYOUT, defined once (aegis/docs/extcid-v3/FORMAT.md, the normative copy of
;; aegis/docs/extcid-v3/IMPL-PLAN.md §2).
;;
;; Invariant A: every constant of the layout lives here and is referenced by name; no other kernel module keeps a copy
;; of a width, an offset or a flag value. kernel.vs splices this body into the one kernel module, so every module sees
;; these globals. A module assembled apart from kernel.vs (the DSL-ported boot / slab_io / vars / program_runtime /
;; closures) may carry a same-named global only with the value below; scripts/check-extcid-consts refuses any other.
;;
;; Two things share the name. The OWN HEADER is the first 256 bytes of every block (the body begins at 256, the type
;; tag sits at 256). The SLOT is the 64-byte copy of a child's core that a parent holds for each child it references.
;; Nothing else lives in this file: body layouts (257, 261, 265, ...) belong to each collection.

(ns vs.kernel.wasm.extcid {:vs/lang true})

(def body
  '[;; ── sizes (§2.1, §2.4 C, D) ───────────────────────────────────────────────────────────────────────────────
     (wasm/global EXTCID_OWN               256)   ;; the own header; every block body starts here (type tag at 256)
     (wasm/global EXTCID_CORE               64)   ;; the core = one child slot = the child pointer size (stride 64)
     (wasm/global EXTCID_VERSION             3)   ;; the VERSION byte of every v3 header and slot

     ;; ── the core: bytes 0..63 of every own header and the whole of every slot (§2.1) ───────────────────────────
     (wasm/global EXTCID_PAGE_CID_OFF        0)   ;; 16 B: own = the type-CID (invariant B); slot = the child's page-CID
     (wasm/global EXTCID_PAGE_CID_SIZE      16)
     (wasm/global EXTCID_INNER_OFF          16)   ;; 6 B: own = the block's own offset; slot = the child's block offset
     (wasm/global EXTCID_INNER_SIZE          6)
     (wasm/global EXTCID_VERSION_OFF        22)   ;; 1 B = EXTCID_VERSION; byte 23 reserved, 0
     (wasm/global EXTCID_FLAGS_OFF          24)   ;; u32 (§2.3); bytes 28..31 reserved, 0
     (wasm/global EXTCID_FLAGS_SIZE          4)
     (wasm/global EXTCID_SHA_OFF            32)   ;; 32 B: own = the block's digest (§2.6); slot = the child's, 0 while deferred
     (wasm/global EXTCID_SHA_SIZE           32)

     ;; ── the extension: own header bytes 64..255, meaningful only when FLAGS.EXT is set (§2.2) ──────────────────
     (wasm/global EXTCID_EXT_OFF            64)
     (wasm/global EXTCID_EPOCH_OFF          64)   ;; 16 B little-endian u128; writers use the low 8 bytes   HAS_EPOCH
     (wasm/global EXTCID_EPOCH_SIZE         16)
     (wasm/global EXTCID_SPEC_ID_OFF        80)   ;; 32 B: SHA-256(spec bytes ‖ release-hash)              HAS_SPEC_ID
     (wasm/global EXTCID_SPEC_ID_SIZE       32)
     (wasm/global EXTCID_GROUP_OFF         112)   ;; 32 B: the roster or issuer record's block digest       HAS_GROUP
     (wasm/global EXTCID_GROUP_SIZE         32)
     (wasm/global EXTCID_PRINCIPAL_OFF     144)   ;; 32 B: the writer's commitment, key image, token or session hash  HAS_PRINCIPAL
     (wasm/global EXTCID_PRINCIPAL_SIZE     32)
     (wasm/global EXTCID_EVALUATOR_OFF     176)   ;; 16 B: the first 16 bytes of release-hash             with HAS_SPEC_ID
     (wasm/global EXTCID_EVALUATOR_SIZE     16)
     (wasm/global EXTCID_PREV_ROOT_OFF     192)   ;; 32 B: an atom root's previous root digest; 0 at genesis   HAS_PREV
     (wasm/global EXTCID_PREV_ROOT_SIZE     32)
     (wasm/global EXTCID_SPARE_OFF         224)   ;; 32 B: zero; the one band without a field (§2.2)
     (wasm/global EXTCID_SPARE_SIZE         32)
     ;; the attested band hdr[64..191] = EPOCH ‖ SPEC_ID ‖ GROUP_ROOT ‖ PRINCIPAL_COMMIT ‖ EVALUATOR, fed to the digest
     ;; after the image when ATTESTED is set (§2.6, invariant F); PREV_ROOT is never in a digest
     (wasm/global EXTCID_ATTEST_OFF         64)
     (wasm/global EXTCID_ATTEST_SIZE       128)

     ;; ── FLAGS, u32 at 24..27 (§2.3) ──────────────────────────────────────────────────────────────────────────
     (wasm/global EXTCID_F_ACTIVE            1)
     (wasm/global EXTCID_F_HAS_EPOCH         2)   ;; VSv1's meaning; no v3 reader gives bit 1 any other meaning
     (wasm/global EXTCID_F_HAS_SPEC_ID       4)
     (wasm/global EXTCID_F_HAS_PREV          8)   ;; VSv1's HAS_MERKLE position: the root's one 32-byte link
     (wasm/global EXTCID_F_HAS_GROUP        16)
     (wasm/global EXTCID_F_HAS_PRINCIPAL    32)
     (wasm/global EXTCID_F_DBL              64)   ;; MD-1's seal-equality bits, values unchanged
     (wasm/global EXTCID_F_IDENT           128)
     (wasm/global EXTCID_F_ALIAS           256)
     (wasm/global EXTCID_F_XREP            512)
     (wasm/global EXTCID_F_EXT            1024)   ;; the extension band is meaningful (records and atom roots)
     (wasm/global EXTCID_F_ATTESTED       2048)   ;; own bytes 64..191 are part of this block's digest (records)
     ;; masks over the bits above
     (wasm/global EXTCID_F_SEQ_POS         192)   ;; DBL | IDENT: an equal seal does not decide `=`
     (wasm/global EXTCID_F_SEQ_ALL         960)   ;; DBL | IDENT | ALIAS | XREP: the seal-equality bits
     (wasm/global EXTCID_F_SLOT            961)   ;; ACTIVE | the seal-equality bits: all a slot's FLAGS may hold
     (wasm/global EXTCID_F_HAS_ALL          62)   ;; HAS_EPOCH | HAS_SPEC_ID | HAS_PREV | HAS_GROUP | HAS_PRINCIPAL
     (wasm/global EXTCID_F_ZERO          -4096)   ;; bits 12..31 (0xFFFFF000): must be zero
     ])
