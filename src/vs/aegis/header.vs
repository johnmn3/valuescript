(ns vs.aegis.header
  "vs.aegis.header — the VS surface of the ExtCID v3 attestation (IMPL-PLAN.md
   §5 A2, R-A2.4). Marshaling only: each function packs or unpacks bytes and calls one vs.core/rt-* row over one kernel
   export of attest.vs; nothing is computed here that the kernel computes, and nothing is kept — the record's or the
   root's own header is the only state.

   (attest! rec {:epoch e :spec-id s :evaluator v :group-root g :principal-commit p}) — seals the record rec with its
   attested band (kernel seal_block_attested over vs.core/rt-attest!): the 128 bytes EPOCH ‖ SPEC_ID ‖ GROUP_ROOT ‖
   PRINCIPAL_COMMIT ‖ EVALUATOR in header order, e the epoch (a whole number ≥ 0, little-endian in EPOCH's low 8 bytes),
   s 32 bytes (the spec id), v 16 bytes (the first 16 of release-hash), g and p 32 bytes each or nil (absent: the band
   zero, its HAS bit clear). Answers the kernel's code: 0 sealed · -1 rec already carries an extension (attested, or a
   root's stamp), nothing changed · -2 rec is not a map or vector root · -3 a mask bit out of range · -5 an argument is
   not a byte string of its width (nothing reached the kernel).

   (root-stamp! root {:prev-root r :epoch e :spec-id s :evaluator v}) — stamps an atom root (kernel root_stamp over
   vs.core/rt-root-stamp!): r the digest of the root this transition replaced (32 bytes; nil at genesis), e the epoch
   (previous root's + 1; genesis 1). The root's SHA — its CAS key, its `=` — is not touched. Answers 0 · -1 root is a
   record (ATTESTED) · -2 not a map or vector root · -5 a bad argument.

   (header-ext x) — x's extension as a map, or nil when FLAGS.EXT is clear: {:flags :attested? :epoch :spec-id
   :evaluator :group-root :principal-commit :prev-root}, each byte field a byte string, nil when its HAS bit is clear
   (EVALUATOR rides HAS_SPEC_ID). Read by kernel eve_hdr_ext / eve_hdr_flags.

   (header-flags x) — x's own FLAGS word (kernel eve_hdr_flags); nil for a value with no block.

   (seal-verify x) — 1 iff x's digest recomputed now (‖ the attested band when ATTESTED) equals the SHA in its header,
   0 when it does not (kernel eve_seal_verify).

   THE LAYOUT NAMES. The defs below carry extcid.vs's names and values (invariant A's per-module form):
   scripts/check-extcid-consts rule 1 fails the tree when any of them differs from extcid.vs."
  (:require [vs.base.bin :as bytes]))   ; the binary (U1b: was vs.base.net.bytes, byte strings)

;; ── extcid.vs's names, equal values (check-extcid-consts rule 1) ──────────────────────────────────────────────────
(def EXTCID_OWN              256)
(def EXTCID_EXT_OFF           64)
(def EXTCID_SHA_OFF           32)
(def EXTCID_SHA_SIZE          32)
(def EXTCID_EPOCH_OFF         64)
(def EXTCID_EPOCH_SIZE        16)
(def EXTCID_SPEC_ID_OFF       80)
(def EXTCID_SPEC_ID_SIZE      32)
(def EXTCID_GROUP_OFF        112)
(def EXTCID_GROUP_SIZE        32)
(def EXTCID_PRINCIPAL_OFF    144)
(def EXTCID_PRINCIPAL_SIZE    32)
(def EXTCID_EVALUATOR_OFF    176)
(def EXTCID_EVALUATOR_SIZE    16)
(def EXTCID_PREV_ROOT_OFF    192)
(def EXTCID_PREV_ROOT_SIZE    32)
(def EXTCID_ATTEST_OFF        64)
(def EXTCID_ATTEST_SIZE      128)
(def EXTCID_F_HAS_EPOCH        2)
(def EXTCID_F_HAS_SPEC_ID      4)
(def EXTCID_F_HAS_PREV         8)
(def EXTCID_F_HAS_GROUP       16)
(def EXTCID_F_HAS_PRINCIPAL   32)
(def EXTCID_F_EXT           1024)
(def EXTCID_F_ATTESTED      2048)

(def ^:private TWO32 4294967296)

(defn- zeros [n] (bytes/of-ints (repeat n 0)))

(defn- width? [b n] (and (some? b) (or (bytes/bytes? b) (string? b)) (= n (bytes/len (bytes/bin b)))))

(defn- epoch-bytes
  "the EPOCH band: e little-endian in the low 8 bytes, the high 8 zero"
  [e]
  (bytes/join [(bytes/u32le (mod e TWO32)) (bytes/u32le (quot e TWO32)) (zeros (- EXTCID_EPOCH_SIZE 8))]))

(defn attest!
  [rec {:keys [epoch spec-id evaluator group-root principal-commit]}]
  (if (or (not (integer? epoch)) (neg? epoch)
          (not (width? spec-id EXTCID_SPEC_ID_SIZE))
          (not (width? evaluator EXTCID_EVALUATOR_SIZE))
          (and (some? group-root) (not (width? group-root EXTCID_GROUP_SIZE)))
          (and (some? principal-commit) (not (width? principal-commit EXTCID_PRINCIPAL_SIZE))))
    -5
    (let [ctx (bytes/join [(epoch-bytes epoch)
                           (bytes/bin spec-id)
                           (bytes/bin (or group-root (zeros EXTCID_GROUP_SIZE)))
                           (bytes/bin (or principal-commit (zeros EXTCID_PRINCIPAL_SIZE)))
                           (bytes/bin evaluator)])
          mask (bit-or (if (some? group-root) EXTCID_F_HAS_GROUP 0)
                       (if (some? principal-commit) EXTCID_F_HAS_PRINCIPAL 0))]
      (vs.core/rt-attest! rec ctx mask))))

(defn root-stamp!
  [root {:keys [prev-root epoch spec-id evaluator]}]
  (if (or (not (integer? epoch)) (neg? epoch)
          (not (width? spec-id EXTCID_SPEC_ID_SIZE))
          (not (width? evaluator EXTCID_EVALUATOR_SIZE))
          (and (some? prev-root) (not (width? prev-root EXTCID_PREV_ROOT_SIZE))))
    -5
    (vs.core/rt-root-stamp! root (when prev-root (bytes/bin prev-root)) epoch (bytes/bin spec-id) (bytes/bin evaluator))))

(defn header-flags [x] (vs.core/rt-header-flags x))

(defn header-ext
  [x]
  (let [f (vs.core/rt-header-flags x)]
    (when (and (some? f) (not (zero? (bit-and f EXTCID_F_EXT))))
      (let [band (vs.core/rt-header-ext-bin x)   ; the band as a binary (CP30's twin)
            has? (fn [bit] (not (zero? (bit-and f bit))))
            ;; each field a slice of the binary band (vs.base.bin/slice: one kernel cut)
            field (fn [bit off n] (when (has? bit)
                                    (let [o (- off EXTCID_EXT_OFF)] (bytes/slice band o (+ o n)))))
            e (- EXTCID_EPOCH_OFF EXTCID_EXT_OFF)]
        {:flags f
         :attested? (has? EXTCID_F_ATTESTED)
         :epoch (when (has? EXTCID_F_HAS_EPOCH)
                  (+ (bytes/read-u32le band e) (* TWO32 (bytes/read-u32le band (+ e 4)))))
         :spec-id (field EXTCID_F_HAS_SPEC_ID EXTCID_SPEC_ID_OFF EXTCID_SPEC_ID_SIZE)
         :evaluator (field EXTCID_F_HAS_SPEC_ID EXTCID_EVALUATOR_OFF EXTCID_EVALUATOR_SIZE)
         :group-root (field EXTCID_F_HAS_GROUP EXTCID_GROUP_OFF EXTCID_GROUP_SIZE)
         :principal-commit (field EXTCID_F_HAS_PRINCIPAL EXTCID_PRINCIPAL_OFF EXTCID_PRINCIPAL_SIZE)
         :prev-root (field EXTCID_F_HAS_PREV EXTCID_PREV_ROOT_OFF EXTCID_PREV_ROOT_SIZE)}))))

(defn seal-verify [x] (vs.core/rt-seal-verify x))
