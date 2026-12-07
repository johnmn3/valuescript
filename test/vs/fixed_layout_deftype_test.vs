(ns fixed-layout-deftype-test
  "RAM-04, C11 + C12 + C13 — a deftype field marked ^:int32 is a 32-bit
   slot; a deftype whose every field carries a layout hint (^:int32 ^:ref ^:float64 ^:boolean) is ONE fixed-layout slab
   block; `(class inst)` of an instance is the type.

   VSv1 contract: `src/vs/core.js:4388@1b37d45e` (\":int32 — 4 bytes, read/write via readI32/writeI32\"),
   `runtime.js:6538-6610` (V.defType fixed layout, instances are Refs), `deftype_test.js:23-35` (\"creates a type with int32
   fields\"), `:88-111` (\"ref field stores and retrieves Eve collection\"), `:160-185` (\"different types get different
   type-ids\"), `runtime.js:6855-6872` (`_langTypeKey`: a stable typeId per type); Clojure: `(class (T. 1))` is `user.T`,
   the object `T` names. The kernel's fixed-layout struct genus exists (vs/src/vs/kernel/wasm/sstruct.vs: shape_register,
   struct_alloc, struct_set_mut); the slab census (`get-slab-census`: a row per allocator class, :usedBlocks) is the
   observable of C12.

   Not a test of it: test/vs/fin_u5_records_test.vs `fu5-deftype-is-no-map` pins only identity equality and `map?` false."
  (:require [clojure.test :refer [deftest is]]))

(deftype T20 [^:int32 a])
(deftype C [^:ref c])
(deftype P2 [^:int32 x ^:int32 y])
(deftype T [a])

(defn- used-blocks [] (reduce + (map :usedBlocks (get-slab-census))))

(deftest int32-field-is-a-32-bit-slot
  (is (= [1 -2147483648 7] [(.-a (T20. 4294967297)) (.-a (T20. 2147483648)) (.-a (T20. 7))])))

(deftest ref-field-holds-a-collection
  (is (= {:v 2} (.-c (C. {:v 2})))))

;; C12's contract is differential: allocating N instances raises the census block count by N (+ the collection's own blocks). The
;; absolute bound this deftest first carried, `(<= 1000 (- b1 b0) 1100)` over one `for` / `vec` loop, includes the census's own
;; allocation (~770 blocks per `(get-slab-census)` call) and the loop's own 4,160 blocks, so no representation can satisfy it
;; (README, "C12 follow-up unit"). Coordinator's ruling, 2026-10-13: measure (blocks after N instances) - (blocks after the same
;; loop with no instances), the way fixed_layout_struct_test.vs does. An unmeasured loop mints the int boxes 0..999 the measured
;; loops share; each measured interval ends in one census call, so the census's own cost cancels. P2 has no ref field, so the slack
;; beyond N (the ref fields' collections' own blocks) is the 100 the struct test allows.
;; At 4,000 instances, not the 1,000 first carried: the differential at small N carries the chunked-seq
;; transient slack the struct file's census deftest records (973 at 1,000 on main's builder; 4,001 at 4,000 —
;; one block per instance exactly). Same method, honest scale.
;; The arms are loop/recur builds of one shape, not (vec (for …)): MEASURED on the gen2 builder (fix wave B,
;; 2026-10-16) the for/vec form of this same differential reads 5,850 — the chunked-seq machinery's own cost
;; moved between builders (the int arm grew ~1,850 blocks cheaper), and the differential charges that drift to
;; the instances. Same-shape arms leave only the element's cost in the difference: the loop/recur form reads
;; 3,982 in situ on the final gen2 (3,979 as a minimal probe) — one block per instance, the contract, again.
;; The band's floor is 3,900, not 4,000: the differential carries ~20 blocks (0.5%) of inter-arm reuse slack,
;; and the earlier [4000 4400] floor encoded one builder's +1 reading of the for/vec form as if exact. The
;; pin still refuses a two-block instance (~7,960) by a wide margin.
;; Each census reads a SETTLED tally (2026-12-04): since the W2b landing (2026-11-13) the toss's flush is batched — a zero waits
;; for the unit's toss, the queue's pressure mark or T = 1,024 zeros this thread parked (tally.vs tl_toss_flush_due) — and a
;; parked block is a used block to the census, so the differential read the batch's phase: MEASURED on the shipped pair
;; (source c50888b67, one process, the interpreter) 2,357 then 4,002 for the same arms back to back, and 5,628 in the suite.
;; A settle before each census (the epoch moved past every parked block, the zero queue flushed: kcas_displaced_old_test.vs's
;; settle) reads 3,997 and 3,997: one block per instance, the contract.
(defn- settle! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))
(defn- build-4000 [f]
  (loop [i 0 acc []]
    (if (< i 4000) (recur (inc i) (conj acc (f i))) acc)))

(deftest instance-is-one-fixed-layout-block
  (let [_    (build-4000 (fn [i] i))
        _    (settle!)
        b0   (used-blocks)
        base (build-4000 (fn [i] i))
        _    (settle!)
        b1   (used-blocks)
        keep (build-4000 (fn [i] (P2. i i)))
        _    (settle!)
        b2   (used-blocks)
        d    (- (- b2 b1) (- b1 b0))]
    (is (= [4000 4000] [(count base) (count keep)]))
    (is (<= 3900 d 4400) (str "the differential " d))))

(deftest class-of-an-instance-is-the-type
  (is (and (= (class (T. 1)) T)
           (identical? (class (T. 1)) (class (T. 2)))
           (instance? T (T. 1))
           (not (instance? T (T20. 1))))))

;; C13 for the fixed-layout (struct) representation: the same type object answers for a struct instance, and
;; T20's own binding is that object (added by the C13 fix unit, 2026-10-13: the plan's deftest above pins the
;; map representation only; ported with the C13 landing, fix wave B).
(deftest class-of-a-struct-instance-is-the-type
  (is (and (= (class (T20. 1)) T20)
           (identical? (class (T20. 1)) (class (T20. 2)))
           (instance? T20 (T20. 1))
           (not (instance? T20 (T. 1))))))
