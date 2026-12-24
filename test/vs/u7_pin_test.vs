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
  (is (= 3 (pin/size-of "abc")) "a string's size is its count; a string is not counted?")
  (is (= 5 (pin/size-of "héllo")))
  (is (= 4 (pin/size-of "x😀y")) "UTF-16 units, as count answers")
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
    ;; vector's root, the carry scope's keep block and the in-place builder, 6 (the count it answers is boxed by the call
    ;; shape, not the body: §7 Q10, ruling (ii)); a trip the conj's ten, its keep and its supersession, 23/2
    (is (= [6 1] (:bound (nth ps 0))))
    (is (= [11506 1] (:bound (nth ps 1))))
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

;; the call shape's own row (§2.7, §7 Q10 ruling (ii)): a number answered through a fn value is boxed at the generic
;; entry (jit_wasm.vs:4874), by value; read from the code, and pinned here against what a call through a fn value reads
(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn shifted [n] (loop [i 0 a 281474976710656] (if (< i n) (recur (inc i) (+ a i)) a)))   ;; 2^48 + the sum
(defn dsum [n] (loop [i 0 a 0.0] (if (< i n) (recur (inc i) (+ a 0.5)) a)))

(deftest the-call-shapes-row
  (let [none {:blocks 0 :freed 0 :classes []}
        one {:blocks 1 :freed 0 :classes [[3 1 0]]}
        two {:blocks 2 :freed 1 :classes [[3 2 1]]}]
    (is (= none (pin/call-shape 45)) "a permanent box")
    (is (= none (pin/call-shape -1024)))
    (is (= none (pin/call-shape 65535)))
    (is (= one (pin/call-shape 65536)) "a long that fits 32 bits: r.bi's block")
    (is (= one (pin/call-shape -2000)))
    (is (= two (pin/call-shape 2147516416)) "past 32 bits: rt-lng-bits, and r.bi's block for the low word, freed")
    (is (= one (pin/call-shape 4295022903)) "both words permanent")
    (is (= two (pin/call-shape 4999950000)))
    (is (= two (pin/call-shape -4999950000)))
    (is (= {:blocks 3 :freed 2 :classes [[3 3 2]]} (pin/call-shape 281474976810784)) "neither word permanent")
    (is (= two (pin/call-shape 0.5)) "a double: r.bf's block, freed, and num-double's")
    (is (= one (pin/call-shape 3.0)) "r.bf's cache: integral in [0, 4096)")
    (is (= two (pin/call-shape 4096.0)))
    (is (nil? (pin/call-shape :k)) "a heap value: no box")
    (is (nil? (pin/call-shape [1])))))

(deftest the-call-shapes-row-is-what-a-call-reads
  ;; each value's row equals what calling the definition through a fn value measures (MEASURED, U7 §5 probe 16)
  (doseq [[nm f n] [["long-add" long-add 0] ["long-add" long-add 1000] ["long-add" long-add 65537]
                    ["long-add" long-add 92683] ["long-add" long-add 100000] ["shifted" shifted 3]
                    ["shifted" shifted 448] ["dsum" dsum 1] ["dsum" dsum 6] ["dsum" dsum 1000]]]
    (let [m (pin/measure (fn [] (f n)))]
      (is (= (pin/call-shape (:value m)) (select-keys m [:blocks :freed :classes]))
          (str nm " " n " = " (pr-str (:value m)) ": " (pr-str (dissoc m :value)))))))

;; (defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc))) in A-normal form
(def long-add-cir
  [0 :defn "u7-pin-test/long-add" ["n"]
   [1 :loop [["i" [2 :const 0]] ["acc" [3 :const 0]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "+" ["raw" "raw"] [12 :var "acc"] [13 :var "i"]]]
     [14 :var "acc"]]]])

(deftest a-claim-covers-the-body-only
  ;; the long long-add answers is made in raw flight, so the call shape boxes it, not the body: ^:no-alloc is proved
  ;; of it, and pin! reads the body at 0 blocks, the call shape's row subtracted (1 block at 1,000; 2 at 100,000,
  ;; a long past 32 bits)
  (let [cert (infer/def-certificate! "u7-pin-test/long-add" long-add-cir [[:no-alloc]] {})
        r (check/check cert)]
    (is (check/raw-result? long-add-cir))
    (is (:ok r) (pr-str (:refused r)))
    (is (= [[:no-alloc]] (:claims r)))
    (doseq [[n shape] [[0 0] [1000 1] [100000 2]]]
      (let [p (pin/pin! cert long-add [n])]
        (is (:ok p) (pr-str p))
        (is (= 0 (:measured p)) (str "long-add " n))
        (is (= shape (:call-shape p)) (str "long-add " n ": the call shape's row, subtracted"))))
    (is (= 4999950000 (long-add 100000)))))

;; measured on `mk`, the loop that answers its vector: 373 blocks at n = 10,000 against the claim's 101. conj-loop
;; answers only its count, and since THE LONG BUFFER (analyzer.vs zl-loop-site, 2026-12-19) it makes 47 blocks there —
;; the claim written here as untrue had become true of it (MEASURED, pair 91a4d72e8b862b93: `:measured 47 :failed []`)
(deftest a-claim-the-measurement-contradicts-fails
  (let [cert (str (infer/certificate cir {}) "\ncost claim alloc 1 n:1/100")   ;; unproved, and untrue
        p (pin/pin! cert mk [10000])]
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

;; σ (§3 step 9): conj-loop's certificate bounds σ, but conj-loop was compiled in a namespace that asks for no
;; certificate, so its module is not metered and its call spends none: the pin says so rather than pass on nothing
(deftest a-sigma-pin-measures-only-a-metered-definition
  (let [p (pin/pin-sigma! (infer/certificate cir {}) conj-loop [10])]
    (is (some? (:bound p)) "a counted loop of rows: a σ bound")
    (is (= 0 (:measured p)))
    (is (= [:unmetered] (:failed p)) (pr-str p))
    (is (= 0 (pin/spent (fn [] (conj-loop 10)))))))
