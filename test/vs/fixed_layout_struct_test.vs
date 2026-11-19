(ns fixed-layout-struct-test
  "RAM-04, C12 — what a FIXED-LAYOUT deftype instance (every field
   hinted ^:int32 ^:float64 ^:boolean ^:ref, none ^:mutable: ONE block of the kernel's struct genus, vs/docs/semantics.md
   \"Deftype fields: layout hints and the fixed-layout block\") answers, beside the census count that
   fixed_layout_deftype_test.vs pins: its fields by `.-f`, `get` and a method body's bare name, protocol dispatch and
   `instance?` over the type's key, value equality, the refusal of `set!`, the printer, and the map representation a
   type with a ^:mutable field keeps. Since L20 HOT-2 an un-hinted field is a ref field (code 4) and its type a struct
   too (macros.vs -leg-slab?); the types still held as maps are a record, a deftype with a ^:mutable field (its cell is
   a map entry's value) and the CLJS leg's deftype.

   VSv1 contract: `runtime.js:6538-6610@1b37d45e` (V.defType fixed layout), `deftype_test.js:88-111`, `:215-230`
   (\"int32 and ref fields together\"). `map?` false. Equality is the instance's VALUE (lane M struct-defect, 2026-11-16;
   the operator's ruling of 2026-11-15: \"We have strong equality in VS, with merkle hashing everywhere\"): two instances
   of one type with equal fields are `=`. This file pinned Clojure's Object.equals (`(= p (Pt. 1 2))` false) before;
   test/vs/struct_value_test.vs holds the rule's rows.

   Fails on a builder without macros.vs / analyzer.vs / core.vs / program_runtime.vs / kernel.wasm of this change (the
   shape-register rows and the struct block do not exist there); the expected end state is every deftest PASS."
  (:require [clojure.test :refer [deftest is]]))

(defprotocol Shape (area [s]) (tag [s]))

(deftype Pt [^:int32 x ^:int32 y])
(deftype Pt2 [^:int32 x ^:int32 y])
(deftype Rect [^:float64 w ^:float64 h]
  Shape
  (area [this] (* w h))
  (tag [this] :rect))
(deftype Flag [^:boolean on ^:int32 n ^:ref r])
(deftype Mixed [^:int32 a b])
(deftype MutCell [^:int32 a ^:mutable b])

(deftest every-field-kind-reads-back
  (let [f (Flag. true 7 [1 2])]
    (is (= [true 7 [1 2]] [(.-on f) (.-n f) (.-r f)])))
  (is (= [false 0 nil] (let [f (Flag. nil 0 nil)] [(.-on f) (.-n f) (.-r f)])))
  (is (= [1.5 2.5] (let [r (Rect. 1.5 2.5)] [(.-w r) (.-h r)]))))

(deftest ref-field-holds-any-value
  (is (= :k (.-r (Flag. true 1 :k))))
  (is (= "s" (.-r (Flag. true 1 "s"))))
  (is (= {:a [1 2]} (.-r (Flag. true 1 {:a [1 2]})))))

(deftest fields-read-through-get-and-a-method-body
  (let [r (Rect. 1.5 2.5)]
    (is (= 1.5 (get r :w)))
    (is (= nil (get r :nope)))
    (is (= :not-found (get r :nope :not-found)))
    (is (= 3.75 (area r)))))

(deftest protocol-dispatch-and-instance-read-the-type-key
  (let [r (Rect. 1 2)]
    (is (= :rect (tag r)))
    (is (instance? Rect r))
    (is (not (instance? Pt r)))
    (is (satisfies? Shape r))))

(deftest two-types-of-one-field-list-are-two-types
  (is (instance? Pt (Pt. 1 2)))
  (is (not (instance? Pt (Pt2. 1 2))))
  (is (not (instance? Pt2 (Pt. 1 2)))))

(deftest value-equality-and-no-map
  (let [p (Pt. 1 2)]
    (is (= p p))
    (is (= p (Pt. 1 2)))
    (is (not= p (Pt. 1 3)))
    (is (not= p (Pt2. 1 2)))
    (is (not (map? p)))
    (is (not (coll? p)))))

(deftest set-bang-of-a-block-field-refuses
  (is (thrown-with-msg? IllegalArgumentException #"immutable field x"
                        (set! (.-x (Pt. 1 2)) 9))))

(deftest the-printer-shows-the-fields
  (let [s (pr-str (Pt. 1 2))]
    (is (re-find #":x 1" s))
    (is (re-find #":y 2" s))
    (is (re-find #"Pt" s))))

(deftest an-unhinted-field-is-a-ref-field
  (let [m (Mixed. 4294967297 :k)]
    (is (= [1 :k] [(.-a m) (.-b m)]))
    (is (not (map? m)))))

(defn- used-blocks [] (reduce + (map :usedBlocks (get-slab-census))))

;; A DIFFERENTIAL census, beside fixed_layout_deftype_test.vs's absolute one. MEASURED on the committed builder (vs run, 2026-10-13):
;; the census itself allocates (each `(get-slab-census)` call leaves ~770 blocks: 16 row maps), and `(vec (for [i (range 1000)] i))`
;; alone costs 4,160-4,190 blocks — so an absolute `(<= 1000 (- b1 b0) 1100)` cannot be met by ANY representation: 1,000
;; one-block instances plus the census's own ~770 already exceed 1,100, and the `for` / `vec` of fixed_layout_deftype_test.vs adds
;; 4,160 more. The loop over plain ints is run once unmeasured (it mints the int boxes 0..999 the
;; measured loops share), then measured, then the same loop over instances: the second delta less the first is the instances'
;; own blocks. On the map representation (an un-hinted field) that difference is 24,971 blocks (25 per instance); on the
;; kernel's struct block it is one per instance.
;; The loops run at 4,000, not the 1,000 this deftest first carried: MEASURED on main's builder (fix wave B,
;; 2026-10-16) the differential at 1,000 reads 973 and at 500 reads 466 — the chunked-seq transient buffers the
;; two loop bodies hold at census time differ by a few dozen blocks at small N (the int loop's elements are
;; pre-minted shared boxes, the instance loop's are fresh blocks), and that slack lands inside the band. At
;; 2,000 the same measurement reads 2,001 and at 4,000 it reads 4,001: one block per instance, exactly, the
;; contract this deftest pins. The band keeps the author's +10% shape at the scale where it is honest.
;; The arms are loop/recur builds of one shape, not (vec (for …)): MEASURED on the gen2 builder (fix wave B,
;; 2026-10-16) the for/vec form of this same differential reads 5,850 — the chunked-seq machinery's own cost
;; moved between builders (the int arm grew ~1,850 blocks cheaper), and the differential charges that drift to
;; the instances. Same-shape arms leave only the element's cost in the difference: the loop/recur form reads
;; 3,982 in situ on the final gen2 (3,979 as a minimal probe) — one block per instance, the contract, again.
;; The band's floor is 3,900, not 4,000: the differential carries ~20 blocks (0.5%) of inter-arm reuse slack
;; (blocks the int arm frees are reused by the instance arm), and the earlier [4000 4400] floor encoded one
;; builder's +1 reading of the for/vec form as if it were exact. The pin still refuses a two-block instance
;; (~7,960) and the map representation (dm below, ~88,000) by a wide margin.
(defn- build-4000 [f]
  (loop [i 0 acc []]
    (if (< i 4000) (recur (inc i) (conj acc (f i))) acc)))

(deftest census-grows-by-one-block-per-instance
  (let [_  (build-4000 (fn [i] i))
        a0 (used-blocks)
        k1 (build-4000 (fn [i] i))
        a1 (used-blocks)
        k2 (build-4000 (fn [i] (Pt. i i)))
        a2 (used-blocks)
        k3 (build-4000 (fn [i] (MutCell. i i)))
        a3 (used-blocks)
        k4 (build-4000 (fn [i] (Mixed. i i)))
        a4 (used-blocks)
        d  (- (- a2 a1) (- a1 a0))
        dm (- (- a3 a2) (- a1 a0))
        dx (- (- a4 a3) (- a1 a0))]
    (is (= [4000 4000 4000 4000] [(count k1) (count k2) (count k3) (count k4)]))
    (is (<= 3900 d 4400))
    ;; MEASURED (atom-domain Phase 3, the Unit C builder 77653acf, 2026-10-21): dm 36,002, 9 blocks an instance, where
    ;; the committed builder reads 71,986 (18): the map representation's build intermediates are freed now (the tally),
    ;; so the 10x bound counted blocks no holder kept. 4x still refuses a two-block instance (2x) and the struct (1x):
    ;; the claim is the representation, not the leak
    (is (< (* 4 d) dm))        ;; a ^:mutable field's type keeps the map representation
    (is (<= 3900 dx 4400))))   ;; an un-hinted (ref) field's type is one block too (L20 HOT-2)
