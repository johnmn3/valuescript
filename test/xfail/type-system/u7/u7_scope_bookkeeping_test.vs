;; vs-test-timeout: 300
;; gaps: TS-U7.9
(ns u7-scope-bookkeeping-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.4b): a certificate's bound is over what the ALLOCATOR counts
   for the call (vs.memstat/lap!) — the blocks of the values the call makes AND the blocks the runtime allocates for
   it: THE TALLY's scope log and keep block and a carrying loop's entry (src/vs/kernel/wasm/tally.vs), a long
   result's box at a call through a fn value (program_runtime.vs:21809).

   Red today: the rules count the first kind and have no row for the rest, so each pin below measures over its
   proved bound. MEASURED 2026-12-11 on the shipped pair of 118cc688a, each the same on every repeat: the conj loop
   at 0 trips 5 blocks over a bound of 1; the loop that answers its vector 6 over 1; a raw loop that answers its
   long sum 2 over 0 (the box, and the log chunk of the scope that owns it). Each certificate checks: the defect is
   in what the rules count, and it is fixed by rows read from tally.vs and the rung's code, never by a tolerance in
   the pin."
  (:require [vs.cost.check :as check]
            [vs.cost.infer :as infer]
            [vs.cost.pin :as pin]
            [clojure.test :refer [deftest is]]))

(defn conj-loop [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn mk [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))
(defn sum [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a i)) a)))

(defn- conj-cir [q tail]
  [0 :defn q ["n"]
   [1 :loop [["i" [2 :const 0]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "conj" ["any" "raw"] [12 :var "v"] [13 :var "i"]]]
     tail]]])

(defn- raw-cir [q tail]
  [0 :defn q ["n"]
   [1 :loop [["i" [2 :const 0]] ["a" [3 :const 0]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "+" ["raw" "raw"] [12 :var "a"] [13 :var "i"]]]
     tail]]])

(defn- pinned
  "the certificate checks, and the call measures within it"
  [cir f args]
  (let [cert (infer/certificate cir {})
        r (check/check cert)
        p (pin/pin! cert f args)]
    (is (:ok r) (pr-str (:refused r)))
    (is (some? (:bound p)) "the rules give it a bound")
    (is (:ok p) (pr-str (dissoc p :claims)))))

(deftest a-carrying-loop-at-zero-trips
  (pinned (conj-cir "u7-scope-bookkeeping-test/conj-loop" [14 :op "count" ["any"] [15 :var "v"]]) conj-loop [0]))

(deftest a-loop-that-answers-its-vector
  (pinned (conj-cir "u7-scope-bookkeeping-test/mk" [14 :var "v"]) mk [0]))

(deftest a-long-result
  (pinned (raw-cir "u7-scope-bookkeeping-test/sum" [14 :var "a"]) sum [1000]))
