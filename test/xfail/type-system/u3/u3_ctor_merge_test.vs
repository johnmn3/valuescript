;; vs-test-timeout: 300
;; gaps: TS-U3.5
(ns ts-u3-ctor-merge-test
  "Unit 3, step 8 (docs/type-system/U3-effects-ownership.md §3 step 8), the three readings written 2026-12-18 with this
   file, NOT BUILT, NOT TESTED — it lives here until a pair with them runs it (test/xfail/type-system/README.md):
   · THE CONSTRUCTOR SEEN's merge (analyzer.vs eo-ctor-plan): an assoc of a key the constructor's literal has takes
     that key's place when everything written after it is inert, at any literal size; a new key is appended, up to
     eight entries; one assoc naming a key twice is left as written. The shape is modi's own site,
     `(assoc (new-fn M idx ty locs) :writes …)` over a literal that holds `:writes nil`.
   · THE OWNED CELL under doseq (eo-oc-check's doseq clause, eo-oc-doseq-ok?): a doseq's body forms are statements, its
     colls, :let inits and tests are values.
   · THE OWNED CELL's contains? (eo-oc-keyed): a borrow read of a cell that starts as an empty map or set literal.
   Every shape answers Clojure's whether or not a rewrite takes it; the NEGATIVE shapes are the ones each rule
   refuses. The one allocation pin is u3_final_read_test's form (a shape against its captured twin)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; ── the constructors: a literal that holds the key the site's assoc names, small and past eight entries
(defn- new-st [a b] {:a a :b b :code (volatile! []) :seen (volatile! #{}) :writes nil :at (volatile! 0)})
(defn- new-big [a]
  {:k0 a :k1 1 :k2 2 :k3 3 :k4 4 :k5 5 :k6 6 :k7 7 :k8 8 :k9 9 :code (volatile! []) :writes nil :at (volatile! 0)})
(defn- new-log [log] {:writes nil :n (do (vswap! log conj :lit) 1)})

(defn- emit [F x] (vswap! (:code F) conj x))
(defn- emit-all [F xs] (doseq [x xs] (emit F x)))
(defn- note! [F k] (when-not (contains? @(:seen F) k) (vswap! (:seen F) conj k) (emit F k)))

;; ── THE CONSTRUCTOR SEEN: the assoc names a key the literal has
(defn q-over [n]
  (let [F (assoc (new-st 1 2) :writes (range 3))]
    (dotimes [i n] (emit F i))
    [(:a F) (:b F) (vec (:writes F)) (count @(:code F)) @(:at F)]))
(defn q-over-big [n]
  (let [F (assoc (new-big 7) :writes [n])]
    (dotimes [i n] (emit F i))
    [(:k0 F) (:k9 F) (:writes F) (count @(:code F))]))
(defn q-big [n] (let [F (new-big 7)] (dotimes [i n] (emit F i)) [(:k0 F) (:k9 F) (:writes F) (count @(:code F))]))
(defn q-over-then-new [n]
  (let [F (assoc (new-st 1 2) :writes 5 :extra 6)]
    (dotimes [i n] (emit F i))
    [(:writes F) (:extra F) (count @(:code F))]))
(defn q-over-keys [] (let [F (assoc (new-st 1 2) :writes 5)] (vec (keys F))))
(defn q-over-final [n] (let [F (assoc (new-st 1 2) :writes 5)] (dotimes [i n] (emit F i)) @(:code F)))

;; ── NEGATIVE: the merges eo-ctor-plan refuses (each let runs as written)
(defn q-new-then-over [n]
  (let [F (assoc (new-st 1 2) :extra 6 :writes 5)]
    (dotimes [i n] (emit F i))
    [(:writes F) (:extra F) (count @(:code F))]))
(defn q-twice [] (let [F (assoc (new-st 1 2) :x 1 :x 2)] [(:x F) (:a F)]))
(defn q-order []
  (let [log (volatile! [])
        F (assoc (new-log log) :writes (do (vswap! log conj :assoc) 2))]
    [@log (:writes F) (:n F)]))

;; ── THE OWNED CELL under doseq
(defn q-doseq [n] (let [F {:code (volatile! [])}] (doseq [i (range n)] (emit F i)) (emit-all F [7 8]) @(:code F)))
(defn r-doseq [n]
  (let [F {:code (volatile! [])} g (fn [] F)]
    (doseq [i (range n)] (emit F i))
    (emit-all F [7 8])
    [@(:code F) (some? (g))]))
(defn q-doseq-let [n]
  (let [F {:code (volatile! [])}]
    (doseq [i (range n) :let [j (* 2 i)] :when (even? i)] (vswap! (:code F) conj j))
    @(:code F)))
(defn q-doseq-nested [n]
  (let [F {:code (volatile! [])}]
    (doseq [i (range n) j (range i)] (emit F (+ (* 10 i) j)))
    (count @(:code F))))

;; ── NEGATIVE: a doseq over the cell's own contents is a whole read of it
(defn q-doseq-over-cell [n]
  (let [F {:code (volatile! []) :out (volatile! [])}]
    (dotimes [i n] (emit F i))
    (doseq [x @(:code F)] (vswap! (:out F) conj (* 2 x)))
    @(:out F)))
(defn q-doseq-rebinds [n]
  (let [F {:code (volatile! [])}]
    (doseq [F [{:code (volatile! [])}]] (vswap! (:code F) conj 1))
    (dotimes [i n] (emit F i))
    @(:code F)))

;; ── contains? on a set cell and on a map cell; NEGATIVE on a vector cell
(defn q-note [n] (let [F {:code (volatile! []) :seen (volatile! #{})}] (dotimes [i n] (note! F (mod i 5))) @(:code F)))
(defn q-map-has [n]
  (let [F {:m (volatile! {})}]
    (dotimes [i n] (vswap! (:m F) assoc (mod i 3) i))
    [(contains? @(:m F) 0) (contains? @(:m F) 7) (count @(:m F))]))
(defn q-vec-has [n]
  (let [F {:code (volatile! [])}]
    (dotimes [i n] (emit F i))
    [(contains? @(:code F) 0) (contains? @(:code F) n) (count @(:code F))]))

(deftest an-assoc-of-a-literals-key-answers-clojures
  (doseq [n [0 1 3 10 1000]]
    (testing n
      (is (= [1 2 [0 1 2] n 0] (q-over n)))
      (is (= [7 9 [n] n] (q-over-big n)))
      (is (= [7 9 nil n] (q-big n)))
      (is (= [5 6 n] (q-over-then-new n)))
      (is (= (vec (range n)) (q-over-final n)))))
  (is (= [:a :b :code :seen :writes :at] (q-over-keys)) "the key keeps the place the literal gave it, as assoc keeps it"))

(deftest the-refused-merges-answer-clojures
  (is (= [5 6 3] (q-new-then-over 3)))
  (is (= [2 1] (q-twice)) "assoc takes the later value of a key it names twice")
  (is (= [[:lit :assoc] 2 1] (q-order)) "the literal's values run before the assoc's"))

(deftest a-doseq-answers-clojures
  (doseq [n [0 1 2 5 33 1000]]
    (testing n
      (is (= (conj (vec (range n)) 7 8) (q-doseq n)))
      (is (= [(conj (vec (range n)) 7 8) true] (r-doseq n)))
      (is (= (vec (map (fn [i] (* 2 i)) (filter even? (range n)))) (q-doseq-let n)))
      (is (= (vec (map (fn [i] (* 2 i)) (range n))) (q-doseq-over-cell n)))
      (is (= (vec (range n)) (q-doseq-rebinds n)))))
  (is (= 10 (q-doseq-nested 5)))
  (is (vector? (q-doseq 3))))

(deftest contains-on-a-cell-answers-clojures
  (doseq [n [0 1 4 5 6 100]]
    (testing n
      (is (= (vec (range (min n 5))) (q-note n)))
      (is (= [(pos? n) false (min n 3)] (q-map-has n)))
      (is (= [(pos? n) false n] (q-vec-has n))))))

;; the relative pin: the doseq shape against its captured twin, the same steps (u3_final_read_test's form)
(deftest a-doseq-builds-in-place
  (let [[r1 n1] (allocs #(q-doseq 10000))
        [r2 n2] (allocs #(r-doseq 10000))]
    (is (= r1 (first r2)))
    (is (< (* 2 n1) n2) (str "q-doseq 10000 allocs " n1 ", captured " n2))))
