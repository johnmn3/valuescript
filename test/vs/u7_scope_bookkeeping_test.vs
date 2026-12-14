;; vs-test-timeout: 300
(ns u7-scope-bookkeeping-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.4b): a certificate's bound is over what the ALLOCATOR counts
   for the call (vs.memstat/lap!) — the blocks of the values the call makes AND the blocks the runtime allocates for
   it, which the rules S1-S6 charge from the scope/… rows of vs.cost.axioms: a value kept into the open scope, a
   loop's carry scope, the analyzer's in-place builder, its last-use drop and supersession, and a raw number boxed in
   the body where it meets a heap value. A claim covers the body only (U7 §7 Q10, the coordinator's ruling (ii)): the
   box a number answered raw is put in on its way back through a fn value is the call shape's, which pin! measures
   with each pin and subtracts (vs.cost.pin/call-shape).

   Each pin below measured over its proved bound before those rules (2026-12-11 ET, the shipped pair of 118cc688a):
   the conj loop at 0 trips 5 blocks over a bound of 1, the loop that answers its vector 6 over 1, a raw loop that
   answers its long sum 2 over 0. The defect was in what the rules count, and it was fixed by rows read from the
   code, never by a tolerance in the pin. The bounds now: 6, 13/2 and 0; the count's and the long sum's boxes (1
   block at 1,000 trips) are the call shape's (§7 Q10, ruling (ii))."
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
  "the certificate checks, the rules give it this bound at these arguments, and the call measures within it"
  [cir f args bound]
  (let [cert (infer/certificate cir {})
        r (check/check cert)
        p (pin/pin! cert f args)]
    (is (:ok r) (pr-str (:refused r)))
    (is (= bound (:bound p)) (pr-str p))
    (is (:ok p) (pr-str (dissoc p :claims)))))

(deftest a-carrying-loop-at-zero-trips
  (pinned (conj-cir "u7-scope-bookkeeping-test/conj-loop" [14 :op "count" ["any"] [15 :var "v"]]) conj-loop [0] [6 1]))

(deftest a-loop-that-answers-its-vector
  (pinned (conj-cir "u7-scope-bookkeeping-test/mk" [14 :var "v"]) mk [0] [13 2]))

(deftest a-long-result
  (pinned (raw-cir "u7-scope-bookkeeping-test/sum" [14 :var "a"]) sum [1000] [0 1]))
