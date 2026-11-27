(ns fuse-profiles-test
  "The two fusion routes on one pipeline (analyzer.vs F1, PROFILE B READ AS PROFILE A and THE TWO-ARITY REDUCE; the hook
   walks' THREADING MACROS' STEPS ARE NO CALLS): Profile A — the plain spellings (->> and nested) the analyzer claims —
   and Profile B — injest's x>>, rewritten in the source — must answer what the plain threaded chain answers. Every
   expected value is JVM Clojure 1.12.0's for the plain ->> / nested spelling of the same chain (x>> changes how a chain
   runs, never what it answers)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- a-thread [n] (->> (range n) (map #(* % %)) (filter even?) (map #(mod % 1000003)) (reduce +)))
(defn- a-nested [n] (reduce + (map #(mod % 1000003) (filter even? (map #(* % %) (range n))))))
(defn- b-xthread [n] (x>> (range n) (map #(* % %)) (filter even?) (map #(mod % 1000003)) (reduce +)))
(defn- b-xthread3 [n] (x>> (range n) (map #(* % %)) (filter even?) (map #(mod % 1000003)) (reduce + 0)))
(defn- c-transduce [n] (transduce (comp (map #(* % %)) (filter even?) (map #(mod % 1000003))) + 0 (range n)))

(defn- strs [v] (->> v (map str) (filter #(not= % "x")) (reduce str)))
(defn- biggest [v] (reduce max (filter odd? (map inc v))))
(defn- calls [] (let [n (atom 0)] [(reduce (do (swap! n inc) +) (map inc [1 2 3])) @n]))
(defn- one [v] (reduce (fn [a b] (* 10 (+ a b))) (keep #(when (pos? %) %) v)))
(defn- x-path [m] (x>> m :xs (map inc) (reduce + 0)))
(defn- shadowed [] (let [+ (fn [a x] (if (> a 5) (reduced a) (clojure.core/+ a x)))] (reduce + 0 (map inc (range 10)))))
(defn- into-plain [n] (into [] (map #(* % 3) (filter odd? (map inc (range n))))))
(defn- into-thread [n] (->> (range n) (map inc) (filter odd?) (map #(* % 3)) (into [])))
(defn- into-x [n] (x>> (range n) (map inc) (filter odd?) (map #(* % 3)) (into [])))
(defn- kd [n k] (->> (range n) (map #(mod (* % k) 1000003)) (reduce + 0)))
(defn- kl [n] (let [k 7] (->> (range n) (map #(mod (* % k) 1000003)) (reduce + 0))))
(defn- kf [n lim] (reduce + (filter #(< % lim) (map inc (range n)))))
(defn- top [n] (->> (range n) (map #(mod (* % 7) 11)) (filter odd?) (reduce max 0)))

(deftest the-five-spellings-agree
  (is (= 24935791307 (a-thread 100000)))
  (is (= 24935791307 (a-nested 100000)))
  (is (= 24935791307 (b-xthread 100000)))
  (is (= 24935791307 (b-xthread3 100000)))
  (is (= 24935791307 (c-transduce 100000))))

(deftest x-threading-ending-in-a-three-arity-reduce
  (is (= 30 (x>> (range 10) (map inc) (filter even?) (reduce + 0))))
  (is (= 120 (b-xthread3 10)))
  (is (= 9 (x-path {:xs [1 2 3 4 -6]}))))

(deftest the-two-arity-reduce-seeds-as-clojure
  (testing "empty: F of nothing"
    (is (= 0 (a-thread 0)))
    (is (= 0 (b-xthread 0)))
    (is (= "" (strs ["x" "x"]))))
  (testing "one element: the element, F not called"
    (is (= 0 (a-thread 1)))
    (is (= 7 (one [-1 7 0]))))
  (testing "many: folded from the first element, in order"
    (is (= "ab1" (strs ["a" "x" "b" 1])))
    (is (= 9 (biggest [2 4 8 1])))
    (is (= 230 (one [3 -2 20]))))
  (testing "F is evaluated once"
    (is (= [9 1] (calls)))))

(deftest into-a-vector
  (is (= [3 9 15 21 27] (into-plain 10)))
  (is (= [3 9 15 21 27] (into-thread 10)))
  (is (= [3 9 15 21 27] (into-x 10)))
  (is (= [] (into-plain 0))))

(deftest the-reducing-fn-is-the-one-written
  (is (= 6 (shadowed)))
  (is (= 9 (top 100)))
  (is (= 0 (top 0))))

(deftest stages-closing-over-locals
  (is (= 34999650000 (kd 100000 7)))
  (is (= 0 (kd 0 7)))
  (is (= 3496500 (kl 1000)))
  (is (= 124750 (kf 1000 500))))

(deftest the-stop-step
  (testing "take-while ends the fused loop with the accumulator (Profile A, Profile B, transduce, into)"
    (is (= 1683 (reduce + 0 (take-while #(< % 100) (map #(* % 3) (range 1000))))))
    (is (= 45 (->> (range) (map inc) (take-while #(< % 10)) (reduce +))))
    (is (= 0 (transduce (comp (map inc) (take-while odd?)) + 0 [1 3 5 6 7])))
    (is (= 5 (x>> [1 2 3 4 5] (map inc) (take-while #(< % 4)) (reduce +))))
    (is (= 0 (reduce + (take-while neg? [1 2]))))
    (is (= [2 4 6] (into [] (take-while even? (map #(* 2 %) [1 2 3])))))
    (is (= 20825 (->> (range 1000) (filter odd?) (take-while #(< % 50)) (map #(* % %)) (reduce + 0))))))

(deftest the-counted-steps
  (testing "take: no element past the n-th; take-nth: every n-th from the first; map-indexed: f of the count and the element"
    (is (= 285 (reduce + 0 (take 10 (map #(* % %) (range 1000))))))
    (is (= 25 (->> (range) (filter odd?) (take 5) (reduce +))))
    (is (= 63 (transduce (comp (map inc) (take 3)) + 0 [10 20 30 40 50])))
    (is (= 0 (reduce + 0 (take 0 (range 10)))))
    (is (= 63 (->> (range 20) (take-nth 3) (reduce + 0))))
    (is (= [1 3 5] (into [] (take-nth 2 [1 2 3 4 5]))))
    (is (= 285 (->> (range 10) (map-indexed (fn [i x] (* i x))) (reduce + 0))))
    (is (= [[0 :a] [1 :b] [2 :c]] (into [] (map-indexed vector [:a :b :c]))))
    (is (= 18 (x>> (range 100) (filter even?) (map-indexed (fn [i x] (+ i x))) (take 4) (reduce +))))
    (is (= 148 (transduce (comp (filter odd?) (take-nth 2) (map-indexed +)) + 0 (range 30))))))

(deftest the-sinks
  (testing "count / vec / first / some over a chain F1 reads answer what Clojure answers"
    (is (= 5 (count (filter even? (map inc (range 10))))))
    (is (= 50 (->> (range 100) (map #(* % %)) (filter odd?) count)))
    (is (= 0 (count (filter neg? [1 2 3]))))
    (is (= [2 3 4] (vec (map inc [1 2 3]))))
    (is (= 6 (first (filter #(> % 5) (map #(* 2 %) (range 10))))))
    (is (nil? (first (map inc []))))
    (is (= 40 (some #(when (> % 3) (* 10 %)) (map inc [1 2 3 4 5]))))
    (is (= true (some even? (map inc [1 3 5]))))
    (is (nil? (some (partial < 100) (map inc (range 10)))))
    (is (= 2 (x>> [1 2 3 4] (map inc) (filter even?) count)))
    (is (= 3 (count (take 3 (range 10)))))))

(deftest the-inner-walk
  (testing "mapcat: an inner walk per element (a never-reduced F, no stop or counter); the refused shapes still answer"
    (is (= 110 (reduce + 0 (map inc (mapcat (fn [x] [x x]) (range 10))))))
    (is (= 165 (->> (range 10) (mapcat (fn [x] (repeat x x))) (filter odd?) (reduce + 0))))
    (is (= 10 (transduce (comp (mapcat range) (map inc)) + 0 [1 2 3])))
    (is (= 6 (->> [[1 2] [] [3]] (mapcat identity) (reduce + 0))))
    (is (= 3 (reduce + (mapcat identity [[1] [2]]))))
    (is (= 1 (->> (range 5) (mapcat (fn [x] [x x])) (take 3) (reduce + 0))))
    (is (= 6 (reduce max 0 (mapcat (fn [x] [x (- x)]) (range 7)))))))
