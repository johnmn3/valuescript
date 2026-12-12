;; vs-test-timeout: 300
(ns u7-pin-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.7, §3 step 2): the pin harness itself. Its precondition — a
   window with nothing in it reads nothing, every time, also right after a large structure was dropped — and what it
   answers for calls whose allocation is known from the kernel's code; the sizes and bounds it computes; a certificate
   the inference wrote for a conj loop, the scope rules' blocks included, pinned at n = 0, 1,000 and 100,000; and
   the balanced pin, both ways."
  (:require [vs.cost.axioms :as axioms]
            [vs.cost.check :as check]
            [vs.cost.infer :as infer]
            [vs.cost.pin :as pin]
            [clojure.test :refer [deftest is]]))

(defn conj-loop [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn mk [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))
(defn builds [n] (count (mk n)))
(defn below [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a i)) (< a 0))))
(def held (atom []))
(defn holds [n] (dotimes [i n] (swap! held conj [i i])) (count @held))

(deftest an-empty-window-reads-zero
  (dotimes [_ 3]
    (let [m (pin/measure (fn [] nil))]
      (is (= 0 (:blocks m)) (pr-str m))
      (is (= 0 (:freed m)))
      (is (= 0 (:c15-grown m)))
      (is (= 0 (:c15-shrunk m)))
      (is (= [] (:classes m))))))

(deftest an-empty-window-reads-zero-after-a-large-drop
  ;; a 40,000-element vector built and let go: what its reclaim does later is not the next window's
  (is (= 40000 (builds 40000)))
  (let [m (pin/measure (fn [] nil))]
    (is (= 0 (:blocks m)) (pr-str m))
    (is (= 0 (:c15-grown m)))))

(deftest a-known-allocation-is-read
  ;; one call: vec_create's root, one class-7 block. The window drops the value, so the log chunk its own scope would
  ;; open to keep it is not read (vs.cost.pin's namespace docstring)
  (let [m (pin/measure (fn [] []))]
    (is (= [[7 1 0]] (:classes m)) (pr-str m))
    (is (= 1 (:blocks m)))
    (is (= [] (:value m))))
  (let [v (mk 5)
        m (pin/measure (fn [] (conj v :x)))]       ;; the staging slot (class 4, freed), the tail leaf and the root
    (is (= 3 (:blocks m)) (pr-str (dissoc m :value)))
    (is (= 6 (count (:value m)))))
  ;; one more call: the value's blocks alone
  (let [m (pin/marginal (fn [] []))]
    (is (= 1 (:blocks m)) (pr-str m))
    (is (= [7] (mapv first (:classes m)))))
  (let [v (mk 5)
        m (pin/marginal (fn [] (conj v :x)))]       ;; the staging slot (class 4, freed), the tail leaf and the root
    (is (= 3 (:blocks m)) (pr-str m))
    (is (<= 1 (:freed m))))
  (is (= 0 (:blocks (pin/marginal (fn [] nil))))))

(deftest sizes
  (is (= 5 (pin/size-of 5)))
  (is (= 0 (pin/size-of -3)))
  (is (= 3 (pin/size-of [1 2 3])))
  (is (= 2 (pin/size-of {:a 1 :b 2})))
  (is (= 3 (pin/size-of 2.5)) "a loop counting up to 2.5 makes 3 trips")
  (is (= 0 (pin/size-of -2.5)))
  (is (nil? (pin/size-of :k)))
  (is (nil? (pin/size-of nil))))

(deftest a-bound-at-sizes
  (is (= [3 1] (pin/bound-at {:const [3 1] :coef {}} {})))
  (is (= [1003 1] (pin/bound-at {:const [3 1] :coef {"n" [10 1]}} {"n" 100})))
  (is (= [17 2] (pin/bound-at {:const [1 2] :coef {"n" [1 4] "m" [3 1]}} {"n" 8 "m" 2})))
  (is (some? (try (pin/bound-at {:const [0 1] :coef {"n" [1 1]}} {"n" nil}) nil (catch :default e e)))
      "a term whose parameter has no size is not silently zero"))

;; (defn conj-loop [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v)))) in A-normal form (§2.3)
(def cir
  [0 :defn "u7-pin-test/conj-loop" ["n"]
   [1 :loop [["i" [2 :const 0]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "conj" ["any" "raw"] [12 :var "v"] [13 :var "i"]]]
     [14 :op "count" ["any"] [15 :var "v"]]]]])

(deftest an-inferred-bound-is-over-the-measurement
  (let [cert (infer/certificate cir {})
        r (check/check cert)
        ps (mapv (fn [n] (pin/pin! cert conj-loop [n])) [0 1000 100000])]
    (is (:ok r) (pr-str (:refused r)))
    (doseq [p ps] (is (:ok p) (pr-str p)))
    ;; the bound counts what the runtime allocates for the loop beside the vector (S1-S6, §2.4b): at n = 0 the empty
    ;; vector's root, the carry scope's keep block, the in-place builder and the box of the count it answers, 7; a
    ;; trip the conj's ten, its keep and its supersession, 23/2
    (is (= [7 1] (:bound (nth ps 0))))
    (is (= [11507 1] (:bound (nth ps 1))))
    (is (< (:measured (nth ps 1)) (:measured (nth ps 2))) "it allocates, and more for a larger n")
    (is (nil? (:c15-bound (nth ps 2))) "a conj row bounds no class-15 bytes, so the certificate claims none")
    (is (= 100000 (conj-loop 100000)))))

;; (defn below [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a i)) (< a 0))))
(def raw-cir
  [0 :defn "u7-pin-test/below" ["n"]
   [1 :loop [["i" [2 :const 0]] ["a" [3 :const 0]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "+" ["raw" "raw"] [12 :var "a"] [13 :var "i"]]]
     [14 :op "<" ["raw" "raw"] [15 :var "a"] [16 :const 0]]]]])

(deftest a-raw-loop-is-proved-and-pinned-at-no-blocks
  ;; proved: every op has a raw row at 0, so the bound is the zero form and ^:no-alloc follows. Pinned: 0 blocks at
  ;; 1,000 trips and at 140,000, past 65,535, where a long in a handle would be a block a trip
  (let [cert (infer/def-certificate! "u7-pin-test/below" raw-cir [[:no-alloc] [:unboxed]] {})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (= #{[:no-alloc] [:unboxed]} (set (:claims r))))
    (doseq [n [1000 140000]]
      (let [p (pin/pin! cert below [n])]
        (is (:ok p) (pr-str p))
        (is (= 0 (:measured p)))
        (is (= 0 (:c15-grown p)))))))

(deftest a-claim-the-measurement-contradicts-fails
  (let [cert (str (infer/certificate cir {}) "\ncost claim alloc 1 n:1/100")   ;; unproved, and untrue
        p (pin/pin! cert conj-loop [10000])]
    (is (not (:ok p)))
    (is (= [:alloc] (:failed p)) (pr-str p))
    (is (not (:ok (check/check cert))) "the checker refuses the claim too")))

(deftest balanced-both-ways
  (let [head (str "cost v1 resources=blocks axioms=" (axioms/axioms-id) "\n"
                  "cost cir [0 :defn \"u7-pin-test/f\" [\"n\"] [1 :any \"hand-written\"]]\n")
        drops (pin/pin-balanced! (str head "cost kept blocks 0\ncost claim balanced\n") builds [1000] [10000])
        keeps (do (reset! held [])
                  (pin/pin-balanced! (str head "cost kept blocks 1\ncost claim balanced\n") holds [1000] [10000]))
        none (pin/pin-balanced! (str head "cost claim balanced\n") builds [1000] [10000])]
    (is (:ok drops) (pr-str drops))
    (is (= pin/resolution (:resolution drops)) "what the live census cannot tell from none")
    (is (not (:ok keeps)) (pr-str keeps))
    (is (pos? (:kept-large keeps)))
    (is (not (:ok none)) "a balanced claim with no kept bound is not pinned ok")))

(deftest sigma-has-no-counter
  (let [e (try (pin/pin-sigma! (infer/certificate cir {}) conj-loop [10]) nil (catch :default e e))]
    (is (some? (:vs.cost/no-sigma-counter (ex-data e))))))
