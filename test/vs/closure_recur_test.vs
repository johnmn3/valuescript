(ns closure-recur-test
  "A fn that closes over locals and recurs to its own head: the recur rebinds the fn's parameters, never what it closes over.
   program_runtime.vs clolift puts the captures in front of the parameters; before rc_walk gave them to the recur as well, its
   values went to the captures' slots: `(defn c [k] (fn [n] (if (= n 0) k (recur (dec n))))) ((c 7) 3)` never ended.
   Each shape's answer is Clojure 1.12's (this file passes there). Every turn counts in `turns`, so a wrong recur ends as
   :ran-away instead of running for ever."
  (:require [clojure.test :refer [deftest is]]))

(def turns (atom 0))
(defn away? "counts a turn; true past 40" [] (> (swap! turns inc) 40))
(defn ran [f] (reset! turns 0) (try (f) (catch Exception e (str "threw " (.getMessage e)))))

(defprotocol Down (down [this n] [this n acc]))

;; one maker a shape: the locals the fn closes over are the maker's parameters
(defn one-one [k] (fn [n] (cond (away?) :ran-away (= n 0) k :else (recur (dec n)))))
(defn one-two [k] (fn [n acc] (cond (away?) :ran-away (= n 0) [k acc] :else (recur (dec n) (conj acc n)))))
(defn two-one [a b] (fn [n] (cond (away?) :ran-away (= n 0) [a b n] :else (recur (dec n)))))
(defn two-two [a b] (fn [n acc] (cond (away?) :ran-away (= n 0) [a b acc] :else (recur (dec n) (conj acc n)))))
(defn four-three [a b c d] (fn [xs n m] (cond (away?) :ran-away (nil? xs) [a b c d n m] :else (recur (next xs) (+ n (first xs)) (inc m)))))
(defn six-one [a b c d e f] (fn [n] (cond (away?) :ran-away (= n 0) [a b c d e f] :else (recur (dec n)))))
(defn four-four [a b c d] (fn [n x y z] (cond (away?) :ran-away (= n 0) [a b c d x y z] :else (recur (dec n) y z (+ x n)))))
(defn one-none [k c] (fn [] (cond (away?) :ran-away (< (swap! c inc) 5) (recur) :else [k @c])))
(defn swapped [k] (fn [a b n] (cond (away?) :ran-away (= n 0) [k a b] :else (recur b a (dec n)))))
(defn sums [k] (fn [i a b] (cond (away?) :ran-away (= i k) [i a] :else (recur (inc i) b (+ a b)))))
(defn halves [k] (fn [x n] (cond (away?) :ran-away (= n 0) [k x] :else (recur (* 0.5 x) (dec n)))))
(defn calls-it [f] (fn [n] (cond (away?) :ran-away (> n 20) n :else (recur (f n)))))
(defn short-fn [k] #(cond (away?) :ran-away (> % 3) [k %] :else (recur (inc %))))
(defn destructured [k] (fn [[x & more] n] (cond (away?) :ran-away (nil? x) [k n] :else (recur more (+ n x)))))
(defn variadic [k] (fn [n & xs] (cond (away?) :ran-away (= n 0) [k (vec xs)] :else (recur (dec n) (rest xs)))))
(defn rest-only [k] (fn [& xs] (cond (away?) :ran-away (nil? (next xs)) [k (first xs)] :else (recur (next xs)))))
(defn arities [k] (fn ([n] (cond (away?) :ran-away (= n 0) [k :one] :else (recur (dec n))))
                    ([n acc] (cond (away?) :ran-away (= n 0) [k acc] :else (recur (dec n) (conj acc n))))))
(defn named [q] (fn go [bs n] (cond (away?) :ran-away (nil? bs) [@q n] (= 9 (first bs)) (go (next bs) 0) :else (recur (next bs) (inc n)))))
(defn named-value [k] (fn go [n fs] (cond (away?) :ran-away (= n 0) [k (mapv (fn [f] (f 0 [])) fs)] :else (recur (dec n) (conj fs go)))))
(defn in-letfn [k] (letfn [(go [n] (cond (away?) :ran-away (= n 0) [k n] :else (recur (dec n))))] go))
(defn letfn-two [k] (letfn [(ev [n] (cond (away?) :ran-away (= n 0) [k :even] (= n 1) (od 0) :else (recur (- n 2))))
                            (od [n] (if (= n 0) [k :odd] (ev n)))] ev))
(defn both-recur [k] (fn [n out]
                       (if (or (away?) (= n 0))
                         [k out]
                         (let [g (fn [m acc] (cond (away?) :ran-away (= m 0) [k n acc] :else (recur (dec m) (inc acc))))]
                           (recur (dec n) (conj out (g n 0)))))))
(defn two-deep [a] (fn [b] (fn [n] (cond (away?) :ran-away (= n 0) [a b] :else (recur (dec n))))))
(let [k :closed]
  (extend-type clojure.lang.Keyword
    Down
    (down ([this n] (cond (away?) :ran-away (= n 0) [k this] :else (recur this (dec n))))
          ([this n acc] acc))))
(defn tail-let [k] (fn [n] (let [m (dec n)] (if (or (away?) (< m 0)) [k m] (let [p m] (recur p))))))
(defn tail-case [k] (fn [n] (if (away?) :ran-away (case n 0 [k :zero] 3 (recur 1) (recur (dec n))))))
(defn tail-when-let [k] (fn [xs n] (if (away?) :ran-away (if-not xs [k n] (when-let [s (seq xs)] (recur (next s) (inc n)))))))
(defn tail-if-let [k] (fn [m n] (if-let [x (and (not (away?)) (get m n))] (recur m x) [k n])))
(defn tail-do-when [k] (fn [n] (when-not (away?) (do (when k (if (or (= n 0) false) [k n] (recur (dec n))))))))
(defn tail-and-or [k] (fn [n] (or (when (or (away?) (= n 0)) [k n]) (and k (recur (dec n))))))
(defn after-try [k] (fn [n acc]
                      (let [x (try (if (= n 2) (throw (ex-info "two" {})) n) (catch Exception e k))]
                        (cond (away?) :ran-away (= n 0) [k acc] :else (recur (dec n) (conj acc x))))))
(defn fn-in-try [k] (fn [n] (try ((fn [m] (cond (away?) :ran-away (= m 0) (throw (ex-info "end" {:k k})) :else (recur (dec m)))) n)
                                 (catch Exception e [k (:k (ex-data e))]))))
(defn with-loop [k] (fn [n acc]
                      (if (or (away?) (= n 0))
                        [k acc]
                        (let [s (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s k)) s))]
                          (recur (dec n) (conj acc s))))))
(defn loop-only [k] (fn [n] (loop [i n acc []] (cond (away?) :ran-away (= i 0) [k n acc] :else (recur (dec i) (conj acc k))))))
(defn loop-of-one [k] (fn [n m] (if (or (away?) (= m 0)) [k n m] (recur (loop [i 0] (if (< i k) (recur (inc i)) (+ n i))) (dec m)))))
(defn with-doseq [k] (fn [n c]
                       (if (or (away?) (= n 0))
                         [k @c]
                         (do (doseq [x [1 2]] (swap! c + (* k x))) (dotimes [i 2] (swap! c + i)) (recur (dec n) c)))))
(defn of-a-loop [] (loop [i 0 fs []] (if (= i 3) (mapv (fn [f] (f 2)) fs)
                                       (recur (inc i) (conj fs (fn [n] (cond (away?) :ran-away (= n 0) i :else (recur (dec n)))))))))
(defn to-map [k] (mapv (fn [n] (if (and (not (away?)) (< n k)) (recur (inc n)) n)) [1 9 3]))

(def shapes
  [["one capture, one parameter" 7 (fn [] ((one-one 7) 3))]
   ["one capture, two parameters" [:k [3 2 1]] (fn [] ((one-two :k) 3 []))]
   ["two captures, one parameter" [:a :b 0] (fn [] ((two-one :a :b) 3))]
   ["two captures, two parameters" [:a :b [3 2 1]] (fn [] ((two-two :a :b) 3 []))]
   ["four captures, three parameters" [1 2 3 4 60 3] (fn [] ((four-three 1 2 3 4) (seq [10 20 30]) 0 0))]
   ["six captures" [1 2 3 4 5 6] (fn [] ((six-one 1 2 3 4 5 6) 3))]
   ["four captures, four parameters" [1 2 3 4 30 12 21] (fn [] ((four-four 1 2 3 4) 2 10 20 30))]
   ["no parameter" [:k 5] (fn [] ((one-none :k (atom 0))))]
   ["parameters swapped" [:k 2 1] (fn [] ((swapped :k) 1 2 3))]
   ["parameters read after they are set" [10 55] (fn [] ((sums 10) 0 0 1))]
   ["a double parameter" [:k 1.0] (fn [] ((halves :k) 8.0 3))]
   ["the captured fn called in the recur" 32 (fn [] ((calls-it (fn [x] (* 2 x))) 1))]
   ["#(…)" [:k 4] (fn [] ((short-fn :k) 0))]
   ["a destructured parameter" [:k 6] (fn [] ((destructured :k) [1 2 3] 0))]
   ["variadic, the rest list given" [:k [:c :d]] (fn [] ((variadic :k) 2 :a :b :c :d))]
   ["variadic, the rest alone" [:k 3] (fn [] ((rest-only :k) 1 2 3))]
   ["several arities, the first" [:k :one] (fn [] ((arities :k) 3))]
   ["several arities, the second" [:k [3 2 1]] (fn [] ((arities :k) 3 []))]
   ["a named fn that calls itself too" [:held 2] (fn [] ((named (atom :held)) (seq [1 9 2 3]) 5))]
   ["a named fn that passes itself" [:k [[:k []] [:k []]]] (fn [] ((named-value :k) 2 []))]
   ["letfn" [:k 0] (fn [] ((in-letfn :k) 3))]
   ["letfn, two fns" [[:k :even] [:k :odd]] (fn [] [((letfn-two :k) 4) ((letfn-two :k) 5)])]
   ["a fn inside a fn, both recur" [:k [[:k 2 2] [:k 1 1]]] (fn [] ((both-recur :k) 2 []))]
   ["captures from two fns out" [:a :b] (fn [] (((two-deep :a) :b) 3))]
   ["extend-type inside a let" [:closed :x] (fn [] (down :x 3))]
   ["tail of let" [:k -1] (fn [] ((tail-let :k) 3))]
   ["tail of case" [:k :zero] (fn [] ((tail-case :k) 5))]
   ["tail of when-let" [:k 3] (fn [] ((tail-when-let :k) [1 2 3] 0))]
   ["tail of if-let" [:k 4] (fn [] ((tail-if-let :k) {1 2, 2 3, 3 4} 1))]
   ["tail of do and when" [:k 0] (fn [] ((tail-do-when :k) 3))]
   ["tail of or and and" [:k 0] (fn [] ((tail-and-or :k) 3))]
   ["after a try" [:k [3 :k 1]] (fn [] ((after-try :k) 3 []))]
   ["the fn inside a try" [:k :k] (fn [] ((fn-in-try :k) 3))]
   ["a loop inside, its recur its own" [2 [6 4 2]] (fn [] ((with-loop 2) 3 []))]
   ["only the loop recurs" [:k 2 [:k :k]] (fn [] ((loop-only :k) 2))]
   ["a loop in the recur's argument" [3 7 0] (fn [] ((loop-of-one 3) 1 2))]
   ["doseq and dotimes inside" [2 14] (fn [] ((with-doseq 2) 2 (atom 0)))]
   ["fns made by a loop" [0 1 2] of-a-loop]
   ["a fn given to mapv" [5 9 5] (fn [] (to-map 5))]])

(deftest a-recur-to-the-fns-head-keeps-what-it-closes-over
  (doseq [[what want f] shapes] (is (= want (ran f)) what)))
