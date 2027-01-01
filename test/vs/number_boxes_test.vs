;; `=` of numbers of every size, and lazy sequences walked, forced once and held. Every expected value is the JVM's.
(ns number-boxes-test
  (:require [clojure.test :refer [deftest is]]))

(def ns- [0 1 2 -1 -2 9 10 255 256 -1024 -1025 4095 4096 4097 65535 65536 65537 1364417100 1364417101 1414748748 1414748749 1397641027 1397641028
          2147483647 2147483648 -2147483648 -2147483649 4294967296 9007199254740991])
(defn there [x] (first (vec (list x))))
(def out (atom 0))
(def n (atom 0))   ;; global: Clojure clears a lazy-seq body's captured locals before a second try

(deftest equality
  (doseq [[i a] (map-indexed vector ns-) [j b] (map-indexed vector ns-)]
    (is (= (= i j) (= a b)) (pr-str a b))
    (is (= (= i j) (= (there a) (there b))) (pr-str a b))
    (is (= (= i j) (not (not= [a] [b]))) (pr-str a b))
    (is (= (= i j) (= {:k a} {:k b})) (pr-str a b))
    (is (= (= i j) (= (+ a 1) (inc b))) (pr-str a b)))
  (doseq [a ns-]
    (is (= [false false false false] [(= a (double a)) (= a nil) (= a (str a)) (= (str a) a)]) (pr-str a))
    (is (= [true false false] [(== a (double a)) (= a :a) (= a [a])]) (pr-str a))
    (is (= [a a] [(there a) (get {a a} (there a))]) (pr-str a))))

(deftest the-type-keys-are-plain-numbers
  (doseq [k [1364417100 1414748748 1397641027]]
    (is (= (str k) (pr-str (there k))))
    (is (= [(+ k 1) (- k 1) (* 2 k)] [(inc (there k)) (dec (there k)) (+ (there k) (there k))]))
    (is (= 1000 (count (filter #(= k %) (repeat 1000 k)))))
    (is (= {k 1000} (frequencies (repeat 1000 k))))))

(defn down [n] (lazy-seq (when (pos? n) (cons n (down (dec n))))))
(deftest lazy-sequences
  (is (= (reverse (range 1 2001)) (down 2000)))
  (is (= 2001000 (reduce + (down 2000))))
  (is (= [0 1 4 9] (take 4 (map #(* % %) (iterate inc 0)))))
  (is (= (map inc (range 500)) (map inc (apply list (range 500)))))
  (is (= "abcabc" (apply str (map identity "abcabc"))))
  (let [s (map (fn [x] (swap! out inc) x) (list 1 2 3))]
    (is (= 0 @out))
    (is (= [1 1] [(first s) @out]))
    (is (= [[1 2 3] 3] [(vec s) @out]))
    (is (= [[1 2 3] 3] [(vec s) @out])))
  (is (= [false true] (let [s (lazy-seq [1])] [(realized? s) (do (first s) (realized? s))])))
  (let [s (lazy-seq (if (= 1 (swap! n inc)) (throw (ex-info "once" {})) [7]))]
    (is (= "once" (try (first s) (catch Exception e (ex-message e)))))
    (is (= [7 2] [(first s) @n])))
  (is (= [1 2 nil false 3] (concat [1] (list 2 nil) (lazy-seq [false 3]))))
  (is (= [nil false nil] (map identity (list nil false nil)))))

(deftest kept-across-a-swap
  (let [a (atom nil)]
    (dotimes [i 50] (swap! a (fn [_] (map #(+ i %) (list 1 2 1364417100)))))
    (is (= [50 51 1364417149] @a))
    (swap! a (fn [s] (doall (map inc s))))
    (is (= [51 52 1364417150] @a))))
