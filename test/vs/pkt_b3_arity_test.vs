(ns pkt-b3-arity-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet B3, work 2a — the seq fns' arities Clojure 1.12 has that had no body here, and their semantics where a
;; body answered otherwise than Clojure: sequence, take-nth, interpose, partition-by, partition-all (core.vs: the
;; "UP1 B3 " section, and the bodies corrected in place). Every expectation is JVM Clojure 1.12's, the
;; corpus's oracle; each deftest names what the previous landing (bake 4) answered before.

;; before: `RUN-TRIP form 4 sequence` (c3310–c3314) — sequence/1 had no body
(deftest sequence-of-a-plain-source
  (is (= [() () () ()] [(sequence nil) (sequence []) (sequence "") (sequence {})]))
  (is (seq? (sequence nil)))
  (is (= [true false] (let [l (list 1 2) v (vec (range 3))] [(identical? l (sequence l)) (identical? v (sequence v))])))
  (is (= [1 2] (sequence [1 2])))
  (is (= () (sequence (seq (concat [])))))
  (is (= [[:a 1]] (sequence {:a 1})))
  (is (= [\a \b] (sequence "ab")))
  (testing "a seq is handed back unforced"
    (let [a (atom 0)
          s (map (fn [x] (swap! a inc) x) [1 2 3])]
      (is (identical? s (sequence s)))
      (is (= 0 @a))))
  (is (= :iae (try (sequence 5) (catch IllegalArgumentException _ :iae)))))

;; before: `RUN-TRIP form 4 take-nth` (c1099 c1100 c3380) — take-nth/1 had no body
(deftest take-nth-transducer
  (is (= [1 3 5] (vec (sequence (take-nth 2) [1 2 3 4 5 6]))))
  (is (= [1 4] (into [] (take-nth 3) [1 2 3 4 5])))
  (is (= [0 2 4 6 8] (into [] (take-nth 2) (range 10))))
  (is (= [] (into [] (take-nth 2) [])))
  (is (= 9 (transduce (take-nth 2) + [1 2 3 4 5])))
  (is (= [0 3 6] (vec (take 3 (sequence (take-nth 3) (range))))))
  (is (= [1 3] (into [] (comp (take-nth 2) (take 2)) [1 2 3 4 5 6])))
  (is (= [1 5] (into [] (comp (filter odd?) (take-nth 2)) [1 2 3 4 5 6])))
  (is (= [0 5000 10000] (into [] (take-nth 5000) (range 12000))))
  (testing "Clojure's (zero? (rem i n)): a negative step by its magnitude, a 0 step rem's ArithmeticException"
    (is (= [0 2 4] (into [] (take-nth -2) (range 5))))
    (is (= :ae (try (into [] (take-nth 0) [1 2]) (catch ArithmeticException _ :ae))))
    (is (= [] (into [] (take-nth 0) [])))))

;; before: `RUN-TRIP form 4 interpose` (c1096 c3381) — interpose/1 had no body
(deftest interpose-transducer
  (is (= ["a" "," "b"] (vec (sequence (interpose ",") ["a" "b"]))))
  (is (= [1 :x 2] (into [] (interpose :x) [1 2])))
  (is (= [] (into [] (interpose :x) [])))
  (is (= [1] (into [] (interpose :x) [1])))
  (is (= [0 :s 1 :s 2] (vec (take 5 (sequence (interpose :s) (range))))))
  (is (= "a-b-c" (transduce (interpose "-") str ["a" "b" "c"])))
  (testing "a sep that ends the run drops the input after it"
    (is (= [1 :s] (into [] (comp (interpose :s) (take 2)) [1 2 3])))))

;; before: `RUN-TRIP form 4 partition-by` (c4888 c4889) — partition-by/1 had no body
(deftest partition-by-transducer
  (is (= [[1 1] [2 4] [5]] (into [] (partition-by odd?) [1 1 2 4 5])))
  (is (= [[1 1] [2 4]] (into [] (comp (partition-by odd?) (take 2)) [1 1 2 4 5 5])))
  (is (= [] (into [] (partition-by odd?) [])))
  (is (vector? (first (into [] (partition-by odd?) [1 2]))))
  (is (= [[0 1 2] [3 4 5]] (vec (take 2 (sequence (partition-by (fn [x] (quot x 3))) (range))))))
  (is (= [2 1] (into [] (comp (partition-by odd?) (map count)) [1 1 2])))
  (is (= [[1 1] [2]] (into [] (comp (take 3) (partition-by odd?)) [1 1 2 4])))
  (testing "f once an item; runs keyed by ="
    (let [a (atom 0)]
      (into [] (partition-by (fn [x] (swap! a inc) (odd? x))) [1 1 2 3])
      (is (= 4 @a)))
    (is (= [[[1] [1]] [[2 3]]] (into [] (partition-by (fn [x] [(count x)])) [[1] [1] [2 3]])))))

;; before: `RUN-TRIP form 4 partition-all` (c3337) — partition-all/3 had no body; (take 2 (partition-all 0 [1 2]))
;; trapped (wasm unreachable)
(deftest partition-all-with-a-step
  (is (every? seq? (partition-all 2 2 [1 2 3 4])))
  (is (= [[1 2] [3 4] [5]] (partition-all 2 2 [1 2 3 4 5])))
  (is (= [[0 1 2] [2 3 4] [4 5]] (partition-all 3 2 (range 6))))
  (is (= [[0 1] [3 4]] (partition-all 2 3 (range 5))))
  (is (= () (partition-all 2 2 nil)))
  (is (= [[0 1] [2 3]] (take 2 (partition-all 2 2 (range)))))
  (is (= 0 (let [a (atom 0)] (partition-all 2 2 (map (fn [x] (swap! a inc) x) (range 5))) @a)))
  (testing "counts read as take and nthrest read them"
    (is (= [() () ()] (partition-all 0 1 [1 2 3])))
    (is (= [[1 2] [1 2] [1 2]] (take 3 (partition-all 2 0 [1 2 3]))))
    (is (= [[1 2 3] [4 5 6]] (partition-all 2.5 [1 2 3 4 5 6])))
    (is (= [() ()] (take 2 (partition-all 0 [1 2]))))))

;; before: (take-nth 0 coll) threw an IllegalArgumentException of its own
(deftest take-nth-of-a-step-below-one
  ;; Clojure's (take-nth n coll) is (cons (first s) (take-nth n (drop n s))): a step that drops nothing repeats the
  ;; first item for ever
  (is (= [1 1 1] (take 3 (take-nth 0 [1 2 3]))))
  (is (= [1 1 1] (take 3 (take-nth -1 [1 2 3]))))
  (is (= () (take-nth 0 [])))
  (is (= [1 4] (take-nth 2.5 [1 2 3 4 5 6]))))

;; before: sequence/2 read a fn transducer as if it were a descriptor — (sequence cat [[1 2] [3]]) threw (message "cat")
(deftest sequence-of-a-fn-transducer
  (is (= [1 2 3 4] (sequence cat [[1 2] [3 4]])))
  (is (= [2 4 6] (sequence (fn [rf] (fn ([] (rf)) ([r] (rf r)) ([r x] (rf r (* 2 x))))) [1 2 3])))
  (is (= () (sequence cat [])))
  (is (seq? (sequence cat [])))
  (is (= [0 1 2] (take 3 (sequence cat (map vector (range))))))
  (is (= [1 2] (sequence (halt-when (fn [x] (> x 2))) [1 2 3 4])))
  (testing "the completion flushes into the seq"
    (is (= [6] (sequence (fn [rf]
                           (let [n (volatile! 0)]
                             (fn ([] (rf)) ([r] (rf (rf r @n))) ([r x] (vswap! n + x) r))))
                         [1 2 3])))))

;; before: sequence had no body for three or more args — (sequence (map +) [1 2] [3 4]) was `RUN-TRIP form 1 sequence`
(deftest sequence-of-several-colls
  (is (= [11 22] (sequence (map +) [1 2 3] [10 20])))
  (is (= [111 222] (sequence (map +) [1 2] [10 20] [100 200])))
  (is (= [1 3 2 4] (sequence (mapcat vector) [1 2] [3 4])))
  (is (= [11] (sequence (comp (map +) (filter odd?)) [1 2] [10 20])))
  (is (= [[0 :a] [1 :b]] (sequence (map vector) (range) [:a :b])))
  (is (= () (sequence (map +) [] [1 2])))
  (is (= [3 5] (sequence (fn [rf] (fn ([] (rf)) ([r] (rf r)) ([r a b] (rf r (+ a b))))) [1 2] [2 3])))
  (testing "a one-input step: Clojure's ArityException at the first step"
    (is (= :arity (try (sequence (filter odd?) [1 2] [3 4]) (catch clojure.lang.ArityException _ :arity))))
    (is (= () (sequence (filter odd?) [] [3 4])))))
;; before: partition-by/2 built each run eagerly, f once an item — MEASURED (first (partition-by f (range 100)))
;; called f 100 times where Clojure calls it once
(deftest partition-by-runs-are-lazy
  (is (= [[1 1] [2] [3 3]] (partition-by odd? [1 1 2 3 3])))
  (is (every? seq? (partition-by odd? [1 3 2 4])))
  (is (= () (partition-by odd? nil)))
  (testing "a step read calls f once; a run is read as far as it is asked for, so it may be unbounded"
    (is (= 1 (let [a (atom 0)] (first (partition-by (fn [x] (swap! a inc) true) (range 100))) @a)))
    (is (= [0 1 2] (take 3 (first (partition-by (fn [x] true) (range)))))))
  (testing "as Clojure's, f twice on each later run's first item"
    (is (= 6 (let [a (atom 0)] (doall (partition-by (fn [x] (swap! a inc) (odd? x)) [1 1 2 3])) @a)))))
;; before: MEASURED (into [] (partition-all 0) [1 2 3]) was [[1] [2] [3]], (partition-all -1) chunked an item at a
;; time, and (into [] (partition-all 2.5) [1 2 3 4 5]) trapped (wasm unreachable)
(deftest partition-all-transducer-n
  ;; Clojure's ([^long n] (fn [rf] (let [a (java.util.ArrayList. n)] …))): n read as a long, the ArrayList built when
  ;; the transduction starts, a chunk passed on when (= n (.size a))
  (is (= [[1 2] [3 4] [5]] (into [] (partition-all 2.5) [1 2 3 4 5])))
  (is (= [[1 2 3]] (into [] (partition-all 0) [1 2 3])))
  (is (= [] (into [] (partition-all 0) [])))
  (is (= [[1 2]] (sequence (partition-all 0) [1 2])))
  (is (= "Illegal Capacity: -1" (try (into [] (partition-all -1) [1 2]) (catch IllegalArgumentException e (ex-message e)))))
  (is (= "Illegal Capacity: -2" (try (into [] (partition-all -2) []) (catch IllegalArgumentException e (ex-message e)))))
  (is (= [5000 5000 2000] (map count (into [] (partition-all 5000) (range 12000))))))
