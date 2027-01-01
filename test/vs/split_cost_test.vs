;; An automatic split runs its first 64 items once to time them, then splits or does not. Either way the answer is the
;; written form's. Every value here is compared with the same work as a plain loop, which is never split: at lengths on
;; both sides of the 64 items and of 4,095 (where a cheap loop starts to be asked), with a cheap and a dear step, over a
;; vector, a part of one and ranges.
(ns split-cost-test (:require [clojure.test :refer [deftest is testing]]))

(def lengths [0 1 2 3 62 63 64 65 66 117 128 200 1000 4094 4095 4096 4097 9000])

(defn dear [x] (loop [i 0 a (long x)] (if (< i 200) (recur (inc i) (bit-and (+ (* a 31) i) 1048575)) a)))

(defn by-hand [f step init v] (loop [i 0 a init] (if (< i (count v)) (recur (inc i) (f a (step (nth v i)))) a)))

(defn sum-cheap [v] (reduce + 0 (map (fn [x] (* 3 x)) v)))
(defn sum-dear [v] (reduce + 0 (map dear v)))
(defn max-dear [v] (reduce max 0 (map dear v)))
(defn min-dear [v] (reduce min 9000000 (map dear v)))
(defn sum-of-odd [v] (reduce + 0 (map dear (filter odd? v))))
(defn vec-dear [v] (into [] (map dear) v))
(defn count-dear [v] (count (filter (fn [x] (even? (dear x))) v)))
(defn sum-range [n] (reduce + 0 (map dear (range n))))
(defn sum-steps [a b s] (reduce + 0 (map dear (range a b s))))

(deftest a-vector-of-every-length
  (doseq [n lengths]
    (let [v (vec (range n))]
      (testing n
        (is (= (by-hand + (fn [x] (* 3 x)) 0 v) (sum-cheap v)))
        (is (= (by-hand + dear 0 v) (sum-dear v)))
        (is (= (by-hand max dear 0 v) (max-dear v)))
        (is (= (by-hand min dear 9000000 v) (min-dear v)))
        (is (= (by-hand (fn [a x] (if (odd? x) (+ a (dear x)) a)) identity 0 v) (sum-of-odd v)))
        (is (= (by-hand conj dear [] v) (vec-dear v)))
        (is (= (by-hand (fn [a x] (if (even? (dear x)) (inc a) a)) identity 0 v) (count-dear v)))))))

(deftest ranges
  (doseq [n lengths] (is (= (by-hand + dear 0 (vec (range n))) (sum-range n)) n))
  (doseq [[a b s] [[5 69 1] [5 68 1] [-40 5000 1] [0 1300 7] [0 448 7] [0 441 7] [500 0 -1] [9000 -9000 -3] [3 3 1]]]
    (is (= (by-hand + dear 0 (vec (range a b s))) (sum-steps a b s)) [a b s])))

(deftest a-part-of-a-vector
  (let [v (vec (range 10000))]
    (doseq [[a b] [[0 64] [1 65] [31 96] [100 163] [4090 9500] [7 7]]]
      (is (= (by-hand + dear 0 (vec (range a b))) (sum-dear (subvec v a b))) [a b]))))

;; the answer does not hang on which of the two ways the clock chose: many runs, one value
(deftest the-same-answer-every-time
  (let [v (vec (range 5000)) want (by-hand + dear 0 v)]
    (is (= #{want} (set (map (fn [_] (sum-dear v)) (range 40)))))))

(defn stop-at [k x] (if (= x k) (throw (ex-info "stop" {:at x})) (dear x)))
(defn sum-to-stop [k v] (reduce + 0 (map (fn [x] (stop-at k x)) v)))
(defn stopped-at [k v] (try (sum-to-stop k v) (catch clojure.lang.ExceptionInfo e [(ex-message e) (ex-data e)])))

;; a step that throws, inside the timed items and behind them
(deftest a-step-that-throws
  (doseq [n [40 64 200 5000] k [0 5 63 64 65 199 4999]]
    (let [v (vec (range n))]
      (is (= (if (< k n) ["stop" {:at k}] (by-hand + dear 0 v)) (stopped-at k v)) [n k]))))
