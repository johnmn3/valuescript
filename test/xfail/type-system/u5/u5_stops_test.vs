;; vs-test-timeout: 300
;; gaps: TS-U5.1 TS-U5.4
;; WRITTEN 2026-12-18 (second wave), NOT BUILT, NOT RUN: no assertion of this file has been evaluated on any pair, and
;; none of its rows has been run on JVM Clojure. Every row but the `threw?` ones compares a site with its `no-fuse`
;; twin. The `threw?` rows say that Clojure throws there; that is Clojure's by reading (a lazy map over a vector or a
;; chunked range runs its fn over the whole first chunk of 32 before its consumer sees an element; a take transducer
;; reads one element whatever its count), not by a run, and takes the JVM re-check the unit's other written values
;; took before this file moves.
(ns u5-stops-test
  "Unit 5, second wave (docs/type-system/U5-fused-pipelines.md §8, the second 2026-12-18 entry). Three things:
   a pipeline that can stop early — first, some, every?, a take, a take-while, a reducing fn that answers reduced —
   over a stage that throws keeps Clojure's chunk order (§2.5 rule 3 is a rule for pipelines that read their whole
   source); a reduction into a transient the author wrote answers its `no-fuse` twin on both sides of the parallel
   engine's 4,095; and a source that is a let-bound local answers its twin whatever the walk believes of its type,
   a shadowed local included."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- run [g] (try (g) (catch Exception e [:threw (class e)])))
(defn- threw? [r] (if (vector? r) (= :threw (first r)) false))

;; the sites sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's. sNN is the site, tNN
;; the same form under no-fuse.
;; ── a stage that throws, by its own (throw …): unit 3's row of it holds :throw
(defn- boom [x] (if (= x 5) (throw (ex-info "five" {:x x})) x))
(defn- boom0 [x] (if (= x 0) (throw (ex-info "zero" {:x x})) x))
(defn- stop-at-1 [a x] (if (= x 1) (reduced a) (+ a x)))

(defn- s01 [v] (first (map boom v)))
(defn- t01 [v] (no-fuse (first (map boom v))))
(defn- s02 [v] (some zero? (map boom v)))
(defn- t02 [v] (no-fuse (some zero? (map boom v))))
(defn- s03 [v] (every? pos? (map boom v)))
(defn- t03 [v] (no-fuse (every? pos? (map boom v))))
(defn- s04 [v] (reduce + 0 (take 2 (map boom v))))
(defn- t04 [v] (no-fuse (reduce + 0 (take 2 (map boom v)))))
(defn- s05 [v] (reduce + 0 (take-while (fn [x] (< x 2)) (map boom v))))
(defn- t05 [v] (no-fuse (reduce + 0 (take-while (fn [x] (< x 2)) (map boom v)))))
(defn- s06 [v] (into [] (take 2 (map boom v))))
(defn- t06 [v] (no-fuse (into [] (take 2 (map boom v)))))
(defn- s07 [v] (reduce (fn [a x] (if (= x 1) (reduced a) (+ a x))) 0 (map boom v)))
(defn- t07 [v] (no-fuse (reduce (fn [a x] (if (= x 1) (reduced a) (+ a x))) 0 (map boom v))))
(defn- s08 [v] (reduce stop-at-1 0 (map boom v)))
(defn- t08 [v] (no-fuse (reduce stop-at-1 0 (map boom v))))
(defn- s09 [v] (first (map (fn [x] (if (= x 5) (throw (ex-info "five" {:x x})) x)) v)))
(defn- t09 [v] (no-fuse (first (map (fn [x] (if (= x 5) (throw (ex-info "five" {:x x})) x)) v))))
;; a sequence view: the take transducer reads one element whatever its count, so the stage in front of it runs once
(defn- s10 [v] (reduce + 0 (sequence (comp (map boom0) (take 0)) v)))
(defn- t10 [v] (no-fuse (reduce + 0 (sequence (comp (map boom0) (take 0)) v))))
(defn- s11 [v] (count (sequence (comp (map boom0) (take 0)) v)))
(defn- t11 [v] (no-fuse (count (sequence (comp (map boom0) (take 0)) v))))
(defn- s12 [v] (reduce + 0 (sequence (comp (map boom) (take 2)) v)))
(defn- t12 [v] (no-fuse (reduce + 0 (sequence (comp (map boom) (take 2)) v))))
;; nothing stops: the whole source is read in both orders, and the first throw is the same element's
(defn- s13 [v] (reduce + 0 (map boom v)))
(defn- t13 [v] (no-fuse (reduce + 0 (map boom v))))
(defn- s14 [v] (into [] (map boom v)))
(defn- t14 [v] (no-fuse (into [] (map boom v))))

(deftest a-stop-over-a-throwing-stage-keeps-the-chunk-order
  (let [pairs [["first" s01 t01] ["some" s02 t02] ["every?" s03 t03] ["take" s04 t04] ["take-while" s05 t05]
               ["into of a take" s06 t06] ["a literal F that answers reduced" s07 t07]
               ["a named F that answers reduced" s08 t08] ["first over a literal stage" s09 t09]
               ["a sequence's take 0" s10 t10] ["count of a sequence's take 0" s11 t11]
               ["a sequence's take 2" s12 t12] ["reduce of the whole" s13 t13] ["into of the whole" s14 t14]]
        inputs [[] [1] (vec (range 1 4)) (vec (range 40)) (vec (range 100)) (range 40)]]
    (doseq [[nm s t] pairs c inputs]
      (testing (str nm " over " (count c) " elements")
        (is (= (run #(t c)) (run #(s c)))))))
  (testing "Clojure runs the stage over the chunk before the stop is reached, and the throw is the program's answer"
    (let [v (vec (range 40))]
      (is (threw? (run #(s01 v))))
      (is (threw? (run #(s02 v))))
      (is (threw? (run #(s03 v))))
      (is (threw? (run #(s04 v))))
      (is (threw? (run #(s05 v))))
      (is (threw? (run #(s06 v))))
      (is (threw? (run #(s07 v))))
      (is (threw? (run #(s08 v))))
      (is (threw? (run #(s09 v))))
      (is (threw? (run #(s10 v))))
      (is (threw? (run #(s11 v))))))
  (testing "a stop the throw lies behind is no throw"
    (is (= 3 (s04 (vec (range 1 4)))))       ;; 1 + 2: the source holds no 5
    (is (= 1 (s12 (vec (range 40)))))))      ;; 0 + 1: the take transducer stops the source at its second element

;; ── a transient the author wrote is the reduction's one accumulator, on both sides of the engine's 4,095
(defn- h01 [v] (persistent! (reduce conj! (transient []) (map inc v))))
(defn- k01 [v] (no-fuse (persistent! (reduce conj! (transient []) (map inc v)))))
(defn- h02 [v] (persistent! (reduce (fn [a x] (conj! a x)) (transient #{}) (filter even? (map inc v)))))
(defn- k02 [v] (no-fuse (persistent! (reduce (fn [a x] (conj! a x)) (transient #{}) (filter even? (map inc v))))))
(defn- h03 [v] (persistent! (transduce (map inc) (fn ([a] a) ([a x] (conj! a x))) (transient []) v)))
(defn- k03 [v] (no-fuse (persistent! (transduce (map inc) (fn ([a] a) ([a x] (conj! a x))) (transient []) v))))
(defn- h04 [v] (transduce (comp (filter odd?) (map inc)) (fn ([a] (persistent! a)) ([a x] (conj! a x))) (transient []) v))
(defn- k04 [v] (no-fuse (transduce (comp (filter odd?) (map inc)) (fn ([a] (persistent! a)) ([a x] (conj! a x))) (transient []) v)))
(defn- h05 [v] (persistent! (reduce (fn [m x] (assoc! m x (inc x))) (transient {}) (map inc v))))
(defn- k05 [v] (no-fuse (persistent! (reduce (fn [m x] (assoc! m x (inc x))) (transient {}) (map inc v)))))
;; a stage that holds a fold of its own over values that are not all Longs: whatever that inner fold does to finish
;; (by reading, the folds' own protocol: a unit that cannot go on is rerun by the fold that owns it) stays inside the
;; stage, and the outer accumulator receives each element once
(defn- inner-sum [u x] (+ x (reduce + 0 (map inc u))))
(defn- h06 [u v] (persistent! (reduce conj! (transient []) (map (fn [x] (inner-sum u x)) v))))
(defn- k06 [u v] (no-fuse (persistent! (reduce conj! (transient []) (map (fn [x] (inner-sum u x)) v)))))

(def ^:private sizes [0 1 2 7 100 4095 4096 5000 20000])

(deftest a-written-transient-accumulator-answers-its-unfused-twin
  (doseq [n sizes]
    (let [v (vec (range n))]
      (is (= (k01 v) (h01 v)) (str "reduce conj! into a transient vector, " n " elements"))
      (is (= (k02 v) (h02 v)) (str "a literal F into a transient set, " n))
      (is (= (k03 v) (h03 v)) (str "a two-arity literal F under transduce, " n))
      (is (= (k04 v) (h04 v)) (str "the completion seals the transient, " n))
      (is (= (k05 v) (h05 v)) (str "assoc! into a transient map, " n))))
  (testing "each element is in the answer once"
    (is (= 5000 (count (h01 (vec (range 5000))))))
    (is (= (vec (range 1 5001)) (h01 (vec (range 5000)))))
    (is (= 5000 (count (h03 (vec (range 5000)))))))
  (testing "a stage with a fold of its own"
    (let [u (conj (vec (range 5000)) 0.5)]
      (doseq [n [0 1 2 8 70]]
        (let [v (vec (range n))]
          (is (= (k06 u v) (h06 u v)) (str n " elements")))))))

;; ── a let-bound source: the walk may read its type from the let (pl-local-ty; no type today). Whatever it reads, the
;; answer is the twin's — where an inner form binds the name again, the outer let says nothing of the inner value
(defn- w01 [n] (let [v (vec (range n))] (reduce + 0 (map inc v))))
(defn- x01 [n] (no-fuse (let [v (vec (range n))] (reduce + 0 (map inc v)))))
(defn- w02 [n] (let [v (vec (range n))] (into [] (comp (map inc) (filter even?)) v)))
(defn- x02 [n] (no-fuse (let [v (vec (range n))] (into [] (comp (map inc) (filter even?)) v))))
(defn- w03 [n] (let [v [1 2 3]] (let [v (map inc (range n))] (reduce + 0 (filter even? v)))))          ;; a lazy seq under the name
(defn- x03 [n] (no-fuse (let [v [1 2 3]] (let [v (map inc (range n))] (reduce + 0 (filter even? v))))))
(defn- w04 [n] (let [v [1 2 3]] ((fn [v] (reduce + 0 (map inc v))) (range n))))                      ;; a parameter under the name
(defn- x04 [n] (no-fuse (let [v [1 2 3]] ((fn [v] (reduce + 0 (map inc v))) (range n)))))
(defn- w05 [n] (let [v [1 2 3]] (-> (range n) (as-> v (reduce + 0 (map inc v))))))                   ;; as-> under ->: a binder the walk's locals miss
(defn- x05 [n] (no-fuse (let [v [1 2 3]] (-> (range n) (as-> v (reduce + 0 (map inc v)))))))
(defn- w06 [n] (let [v [1 2 3]] (loop [v (seq (range n)) a 0] (if v (recur (next v) (+ a (reduce + 0 (map inc v)))) a))))
(defn- x06 [n] (no-fuse (let [v [1 2 3]] (loop [v (seq (range n)) a 0] (if v (recur (next v) (+ a (reduce + 0 (map inc v)))) a)))))
(defn- w07 [] (let [m {:a 1 :b 2 :c 3}] (reduce + 0 (map (fn [[k x]] x) m))))
(defn- x07 [] (no-fuse (let [m {:a 1 :b 2 :c 3}] (reduce + 0 (map (fn [[k x]] x) m)))))
(defn- w08 [n] (let [m {:a 1 :b 2}] (let [m (zipmap (range n) (range n))] (reduce + 0 (map (fn [[k x]] (+ k x)) m)))))
(defn- x08 [n] (no-fuse (let [m {:a 1 :b 2}] (let [m (zipmap (range n) (range n))] (reduce + 0 (map (fn [[k x]] (+ k x)) m))))))
(defn- w09 [n] (let [v (vec (range n)) w (mapv inc v)] (reduce + 0 (map (fn [x] (* 2 x)) w))))        ;; an INIT that reads an earlier binding
(defn- x09 [n] (no-fuse (let [v (vec (range n)) w (mapv inc v)] (reduce + 0 (map (fn [x] (* 2 x)) w)))))
(defn- w10 [n] (let [v [1 2 3]] (doseq [v [(range n)]] (reduce + 0 (map inc v))) (reduce + 0 (map inc v))))
(defn- x10 [n] (no-fuse (let [v [1 2 3]] (doseq [v [(range n)]] (reduce + 0 (map inc v))) (reduce + 0 (map inc v)))))

(deftest a-let-bound-source-answers-its-unfused-twin
  (doseq [n [0 1 2 7 100 4095 4096 5000]]
    (is (= (x01 n) (w01 n)) (str "a vector, " n))
    (is (= (x02 n) (w02 n)) (str "into from a vector, " n))
    (is (= (x03 n) (w03 n)) (str "shadowed by a let, " n))
    (is (= (x04 n) (w04 n)) (str "shadowed by a parameter, " n))
    (is (= (x05 n) (w05 n)) (str "shadowed by as-> under ->, " n))
    (is (= (x08 n) (w08 n)) (str "a map shadowed by a map, " n))
    (is (= (x09 n) (w09 n)) (str "two bindings, " n))
    (is (= (x10 n) (w10 n)) (str "shadowed by doseq, " n)))
  (doseq [n [0 1 2 7 60]]
    (is (= (x06 n) (w06 n)) (str "shadowed by a loop, " n)))
  (is (= 6 (x07) (w07))))
