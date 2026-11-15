;; vs-test-timeout: 180
;; mm_g1_registry_atoms_test.vs — model-migration P1 (G1 census R20 R21 R22, R23 + V13, R24; D2-43, Act 2's lane
;; claude/mm-act2-g1-interns + the composed cut): the runtime's registries are atoms of the runtime domain — string.vs's
;; intern table (cell 548), kmap.vs's key-ref registry (cell 496), sstruct.vs's shape registry (cell 492), program_runtime's
;; keyword / char / var / namespace intern table (cell 532, R23 + V13) and program_runtime's number intern table
;; (cell 556, R24 — the composed cut's r17r18/a1 carries it; its structural receipt is num_intern_registry_test.vs, not
;; this file). Each cell is a
;; SET-ONCE handle to a kernel-level atom whose value is the registry's persistent HAMT; every insert is a swap
;; (tally.vs THE REGISTRY ATOM), so the superseded path is reclaimed by the tally and no lock, flag or in-place root
;; store remains.
;;
;; What a program sees of them is unchanged by design, so the behavior deftests hold on any pair, before the train
;; carries the change and after: the answers each registry gives (a collection key found again by an equal key built
;; apart; `keys` reading back the block a key names; a string inside a key interned once; a hinted deftype's shape
;; registered once per field list; a keyword, char, var or namespace interned once; a number interned once), at a scale
;; that drives each registry through hundreds of swaps.
;;
;; The structural receipts are `registry-cells-hold-atoms` (548 / 496 / 492) and `intern-cell-holds-an-atom`
;; (532, R23 + V13) and `registry-cells-hold-atoms`' nnext: each cell holds an ATOM block (the kernel atom's type-CID
;; low word 0xD6D6D6D6 at +0), not a bare HAMT root or 0. They read RED on a pair whose kernel predates the change
;; and GREEN once the train's kernel carries it.
;;
;; Run: vs test mm_g1_registry_atoms
(ns mm-g1-registry-atoms-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- ck [i] [i (str "k" (mod i 37)) {:n i}])   ;; a composite key: a vector holding a string and a map

(deftest composite-keys-find-their-entries
  (testing "a map keyed by collections (kmap.vs tkr / fkr; their strings through string.vs string_intern) answers
            every key built apart, and `keys` reads back blocks equal to the keys"
    (let [n 400
          m (reduce (fn [m i] (assoc m (ck i) i)) {} (range n))]
      (is (= n (count m)))
      (is (every? (fn [i] (= i (get m (ck i)))) (range n)))
      (is (= (set (map ck (range n))) (set (keys m))))
      (is (= :miss (get m (ck n) :miss))))))

(deftest equal-keys-built-apart-meet-as-one
  (testing "the registry keeps the FIRST block for a content: two maps keyed by equal collections built at different
            times agree, and re-keying never grows a map"
    (let [a (reduce (fn [m i] (assoc m (ck i) i)) {} (range 200))
          b (reduce (fn [m i] (assoc m (ck i) (- i))) {} (reverse (range 200)))
          c (reduce (fn [m i] (assoc m (ck i) :again)) a (range 200))]
      (is (= (set (keys a)) (set (keys b))))
      (is (= 200 (count c)))
      (is (every? (fn [k] (= (- (get a k)) (get b k))) (keys a))))))

(deftype RgA [^:int32 x ^:int32 y])
(deftype RgB [^:int32 x ^:int32 y])
(deftype RgC [^:float64 w ^:ref r])

(deftest hinted-types-register-their-shapes
  (testing "a hinted deftype's fields read back through its registered shape (sstruct.vs shape_register /
            shape_lookup_sig); two types of one field list are still two types"
    (let [xs (mapv (fn [i] (RgA. i (* 2 i))) (range 300))
          ys (mapv (fn [i] (RgB. i (* 3 i))) (range 300))
          cs (mapv (fn [i] (RgC. (+ 0.5 i) [i])) (range 50))]
      (is (every? (fn [i] (let [p (nth xs i)] (and (= i (.-x p)) (= (* 2 i) (.-y p))))) (range 300)))
      (is (every? (fn [i] (= (* 3 i) (.-y (nth ys i)))) (range 300)))
      (is (= [[3] 3.5] [(.-r (nth cs 3)) (.-w (nth cs 3))]))
      (is (instance? RgA (nth xs 0)))
      (is (not (instance? RgB (nth xs 0)))))))

;; 0xD6D6D6D6: the low word of the kernel ATOM block's type-CID (tally.vs tally_atom_new), read signed or unsigned
(defn- atom-cid-lo? [w] (or (= w -690563370) (= w 3604403926)))

(deftest registry-cells-hold-atoms
  (testing "after use, cells 548 (string intern), 496 (kmap key refs) and 492 (sstruct shapes) each hold a set-once
            handle to an ATOM block — the registries are atoms, not roots republished in place"
    ;; use all three first (a composite key, its strings, a hinted type)
    (let [m {[1 "registry-cells"] :v}
          p (RgA. 1 2)]
      (is (= :v (get m [1 "registry-cells"])))
      (is (= 2 (.-y p)))
      (doseq [c [548 496 492]]
        (let [h (mmap/i32 c)]
          (is (not= 0 h) (str "cell " c " holds a handle"))
          (is (atom-cid-lo? (mmap/i32 h)) (str "cell " c " names an ATOM block")))))))
;; ── R23 + V13: the keyword / char / var / namespace intern table (program_runtime.vs $tab_intern) is an atom too, its
;; set-once handle at cell 532; the open-addressing table written in place at the box table's +32788 is gone ──

(deftest keywords-chars-vars-namespaces-intern-once
  (testing "every text names one block: keywords made at run time (hundreds of the table's swaps) are identical to the
            literal and to each other, find-keyword answers a made one and nothing else, a non-ASCII char is one block,
            and a var and a namespace are found again as the same block"
    (let [n 600
          ks (mapv (fn [i] (keyword "mm-g1" (str "kw" i))) (range n))
          ks2 (mapv (fn [i] (keyword (str "mm-g1/kw" i))) (range n))]
      (is (every? true? (map identical? ks ks2)))
      (is (identical? :mm-g1/kw7 (nth ks 7)))
      (is (identical? (nth ks 599) (find-keyword "mm-g1" "kw599")))
      (is (nil? (find-keyword "mm-g1" "kw-never-made-0x2f")))
      (is (identical? (char 955) (char 955)))
      (is (= 955 (int (char 955))))
      (is (identical? #'composite-keys-find-their-entries (var composite-keys-find-their-entries)))
      (is (identical? (find-ns 'clojure.core) (find-ns 'clojure.core))))))

(deftest intern-cell-holds-an-atom
  (testing "after a keyword is made at run time, cell 532 holds a set-once handle to an ATOM block (red on a pair whose
            kernel predates R23 + V13: the cell is 0 there)"
    (is (keyword? (keyword "mm-g1" (str "cell-" 532))))
    (let [h (mmap/i32 532)]
      (is (not= 0 h) "cell 532 holds a handle")
      (when (not= 0 h)
        (is (atom-cid-lo? (mmap/i32 h)) "cell 532 names an ATOM block")))))
