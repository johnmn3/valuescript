;; vs-test-timeout: 120
(ns clojure.attestation-lang
  ;; the launcher composes the libraries the FIRST ns form requires (vs-wasm-leg lib_chain), so they are named here
  (:require [vs.base.net.bytes] [vs.aegis.header]))

;; `eq` is the core's own `=`, `vs.core/=` (a LANGUAGE namespace's bare `=` until type-system unit N): strict 0
;; (MD-1 C2: eve_seal_eq with neg 0 never decides false by an unequal seal), so a row below asks it whether two
;; records attested in two epochs are equal — invariant H must hold in both modes (A0's ruling, 2026-10-23:
;; eve_seal_eq / eve_val_eq answer 0 when either side is ATTESTED and the bit or the band differ).
(defn eq [a b] (vs.core/= a b))

(ns attestation-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bytes]
            [vs.aegis.header :as h]))

;; ExtCID v3 work A2: the attestation through vs.aegis.header, over attest.vs's
;; exports. R-A2.1 the record's band and bits; R-A2.2 / R-A2.6 a root's stamp outside its digest, invariant G in the
;; map that holds an attested record, invariant H (two equal texts in two epochs are two messages); R-A2.3 the verify.
;; A user namespace: `=` is Clojure's (strict 1), which an unequal seal decides (MD-1). Every offset is the layout's
;; name, through vs.aegis.header's defs (kept equal to extcid.vs by scripts/check-extcid-consts).

(defn- fill [n b] (bytes/of-ints (repeat n b)))
(def spec-id (bytes/of-ints (range 64 (+ 64 h/EXTCID_SPEC_ID_SIZE))))
(def evaluator (fill h/EXTCID_EVALUATOR_SIZE 231))
(def group (fill h/EXTCID_GROUP_SIZE 17))
(def principal (fill h/EXTCID_PRINCIPAL_SIZE 34))
(defn- ctx [epoch] {:epoch epoch :spec-id spec-id :evaluator evaluator :group-root group :principal-commit principal})

(defn- addr [x] (vs.core/rt-addr x))
(defn- hdr [x off n] (bytes/hex (vs.core/rt-block-text (+ (addr x) off) n)))
;; a collection's digest is computed on first need (P5, seal at the crossing, ruled 2026-12-06): until then its SHA bytes
;; read zero. seal-verify is a crossing (attest.vs eve_seal_verify seals a pending block first), so each raw SHA read
;; here is of the digest the block's identity is — what an eager build wrote at construction
(defn- sealed [x] (h/seal-verify x) x)
(defn- sha [x] (hdr (sealed x) h/EXTCID_SHA_OFF h/EXTCID_SHA_SIZE))
(defn- band [x] (hdr x h/EXTCID_ATTEST_OFF h/EXTCID_ATTEST_SIZE))
(defn- ext [x] (hdr x h/EXTCID_EXT_OFF (- h/EXTCID_OWN h/EXTCID_EXT_OFF)))
(defn- has? [x bit] (not (zero? (bit-and (h/header-flags x) bit))))
(defn- epoch-band [e] (bytes/join [(bytes/u32le e) (bytes/u32le 0) (fill (- h/EXTCID_EPOCH_SIZE 8) 0)]))

;; a fresh map root per call (its contents passed in, so no two calls share a literal's block)
(defn- record [text n] (hash-map :text text :n n))

(deftest attest-writes-the-band-and-the-bits
  (let [u (record "hello, room" 1)
        a (record "hello, room" 1)]
    (is (not= (addr u) (addr a)) "two blocks")
    (is (= (sha u) (sha a)) "the twins seal alike before the attest")
    (is (= 0 (h/attest! a (ctx 3))))
    (testing "R-A2.1: own bytes 64..191 are EPOCH ‖ SPEC_ID ‖ GROUP_ROOT ‖ PRINCIPAL_COMMIT ‖ EVALUATOR"
      (is (= (band a) (bytes/hex (bytes/join [(epoch-band 3) spec-id group principal evaluator])))))
    (testing "R-A2.1: the bits"
      (doseq [bit [h/EXTCID_F_EXT h/EXTCID_F_ATTESTED h/EXTCID_F_HAS_EPOCH h/EXTCID_F_HAS_SPEC_ID
                   h/EXTCID_F_HAS_GROUP h/EXTCID_F_HAS_PRINCIPAL]]
        (is (has? a bit) (str "bit " bit)))
      (is (not (has? a h/EXTCID_F_HAS_PREV)) "a record carries no PREV_ROOT"))
    (testing "R-A2.1: the SHA differs from the unattested build"
      (is (not= (sha a) (sha u))))
    (testing "R-A2.1: a second attest! answers -1 and changes nothing"
      (let [b0 (band a) s0 (sha a) f0 (h/header-flags a)]
        (is (= -1 (h/attest! a (assoc (ctx 9) :group-root nil))))
        (is (= b0 (band a)))
        (is (= s0 (sha a)))
        (is (= f0 (h/header-flags a)))))
    (testing "the unattested twin: EXT clear, its extension zero, header-ext nil"
      (is (not (has? u h/EXTCID_F_EXT)))
      (is (nil? (h/header-ext u)))
      (is (= (ext u) (bytes/hex (fill (- h/EXTCID_OWN h/EXTCID_EXT_OFF) 0)))))
    (testing "the value is the value: the attest writes the header, never the entries"
      (is (= "hello, room" (:text a)))
      (is (= 1 (:n a))))
    (is (= 1 (h/seal-verify a)))
    (is (= 1 (h/seal-verify u)))))

(deftest a-flipped-band-byte-fails-the-verify
  ;; R-A2.3: flip any one byte of 64..191 after sealing → 0; restored → 1
  (let [a (record "flip me" 7)]
    (is (= 0 (h/attest! a (ctx 4))))
    (is (= 1 (h/seal-verify a)))
    (let [verified-anyway
          (filterv (fn [i]
                     (let [p (+ (addr a) h/EXTCID_ATTEST_OFF i)
                           b (mmap/u8 p)]
                       (mmap/u8! p (bit-xor b 1))
                       (let [v (h/seal-verify a)]
                         (mmap/u8! p b)
                         (not= 0 v))))
                   (range h/EXTCID_ATTEST_SIZE))]
      (is (= [] verified-anyway) "every flipped byte reads 0"))
    (is (= 1 (h/seal-verify a)) "restored")))

(deftest a-stamped-root-keeps-its-identity
  ;; R-A2.2 / R-A2.6 (invariants F, H): a root's stamp is outside its digest
  (let [r (record "state" 1)
        twin (record "state" 1)
        s0 (sha r)
        prev (vs.core/rt-block-text (+ (addr (sealed twin)) h/EXTCID_SHA_OFF) h/EXTCID_SHA_SIZE)]
    (is (= 0 (h/root-stamp! r {:prev-root prev :epoch 2 :spec-id spec-id :evaluator evaluator})))
    (testing "the SHA is not touched; `=` with the unstamped twin holds"
      (is (= s0 (sha r)))
      (is (= r twin))
      (is (= 1 (h/seal-verify r))))
    (testing "the stamp reads back"
      (let [x (h/header-ext r)]
        (is (= 2 (:epoch x)))
        (is (= (bytes/hex spec-id) (bytes/hex (:spec-id x))))
        (is (= (bytes/hex evaluator) (bytes/hex (:evaluator x))))
        (is (= (bytes/hex prev) (bytes/hex (:prev-root x))))
        (is (nil? (:group-root x)))
        (is (nil? (:principal-commit x)))
        (is (false? (:attested? x)))))
    (testing "the atom's CAS key is the stamped root's SHA"
      (let [at (atom twin)]
        (reset! at r)
        (is (= (addr r) (addr @at)))
        (is (= s0 (sha @at)))))
    (testing "a genesis stamp: PREV_ROOT zero, HAS_PREV set"
      (let [g (record "genesis" 0)]
        (is (= 0 (h/root-stamp! g {:prev-root nil :epoch 1 :spec-id spec-id :evaluator evaluator})))
        (is (has? g h/EXTCID_F_HAS_PREV))
        (is (= (bytes/hex (fill h/EXTCID_PREV_ROOT_SIZE 0)) (bytes/hex (:prev-root (h/header-ext g)))))))
    (testing "a root is not attested; a record is not stamped (H)"
      (let [a (record "a record" 5)]
        (is (= -1 (h/attest! r (ctx 2))))
        (is (= 0 (h/attest! a (ctx 2))))
        (is (= -1 (h/root-stamp! a {:prev-root nil :epoch 3 :spec-id spec-id :evaluator evaluator})))
        (is (= 1 (h/seal-verify a)))))
    (testing "only a map or vector root takes an extension (G)"
      (is (= -2 (h/attest! (list 1 2 3) (ctx 2))))
      (is (= -2 (h/root-stamp! (list 1 2 3) {:epoch 1 :spec-id spec-id :evaluator evaluator})))
      (is (= 0 (h/attest! [1 2 (str "v" 3)] (ctx 2)))))
    (testing "a bad argument never reaches the kernel"
      (is (= -5 (h/attest! (record "x" 1) (assoc (ctx 2) :spec-id (fill 31 0)))))
      (is (= -5 (h/root-stamp! (record "x" 1) {:epoch -1 :spec-id spec-id :evaluator evaluator}))))))

(deftest a-map-holding-an-attested-record-is-untouched
  ;; R-A2.6 / invariant G: the parent of an attested record is an interior value — EXT clear, its extension the same
  ;; bytes as the parent built around the unattested twin; the record binds its parent through its SHA alone (E)
  (let [a (record "posted" 1)
        u (record "posted" 1)
        _ (h/attest! a (ctx 3))
        pa (hash-map :msg a :room "public")
        pu (hash-map :msg u :room "public")]
    (is (not (has? pa h/EXTCID_F_EXT)))
    (is (not (has? pa h/EXTCID_F_ATTESTED)))
    (is (nil? (h/header-ext pa)))
    (is (= (ext pa) (ext pu)) "the parents' extensions are byte-identical")
    (is (= (ext pa) (bytes/hex (fill (- h/EXTCID_OWN h/EXTCID_EXT_OFF) 0))))
    (is (= (addr a) (addr (:msg pa))) "the parent holds the attested record itself")
    (is (has? (:msg pa) h/EXTCID_F_ATTESTED))
    (is (not= (sha pa) (sha pu)) "the record's identity reaches its parent through its SHA")
    (is (= 1 (h/seal-verify pa)))))

(deftest equal-texts-in-two-epochs-are-two-messages
  ;; R-A2.6 / invariant H
  (let [m3 (record "same words" 0)
        m4 (record "same words" 0)
        m3' (record "same words" 0)]
    (is (= m3 m4) "equal before the attest")
    (is (= 0 (h/attest! m3 (ctx 3))))
    (is (= 0 (h/attest! m4 (ctx 4))))
    (is (= 0 (h/attest! m3' (ctx 3))))
    (is (not= (sha m3) (sha m4)))
    (is (not (= m3 m4)) "epochs 3 and 4: two messages")
    (is (not (clojure.attestation-lang/eq m3 m4)) "two messages under the language's strict-0 `=` too")
    (is (= (sha m3) (sha m3')) "the same words, epoch, spec and writer: one digest")
    (is (= m3 m3'))
    (is (clojure.attestation-lang/eq m3 m3'))))

(deftest a-record-carrying-a-double-is-two-messages-too
  ;; R-A2.6 with a double in the record (A0's ruling): the double puts ALIAS beneath the root, so eve_seal_eq steps aside
  ;; from an unequal seal and `=` walks the entries — which are equal. ATTESTED with differing bands must answer first.
  (let [d3 (hash-map :text "same words" :score 1.5)
        d4 (hash-map :text "same words" :score 1.5)
        d3' (hash-map :text "same words" :score 1.5)]
    (is (= d3 d4) "equal before the attest")
    (is (= 0 (h/attest! d3 (ctx 3))))
    (is (= 0 (h/attest! d4 (ctx 4))))
    (is (= 0 (h/attest! d3' (ctx 3))))
    (is (not= (sha d3) (sha d4)))
    (is (not (= d3 d4)) "strict 1: epochs 3 and 4 are two messages, the walk notwithstanding")
    (is (not (clojure.attestation-lang/eq d3 d4)) "strict 0: two messages")
    (is (= d3 d3') "same band, same entries: one message")
    (is (clojure.attestation-lang/eq d3 d3'))
    (let [u (hash-map :text "same words" :score 1.5)]
      (is (not (= d3 u)) "an attested record is not its unattested twin")
      (is (not (clojure.attestation-lang/eq d3 u))))))
