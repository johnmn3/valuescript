;; gaps: L18-M6 · constraints: vs.core/assoc-slab-arm, a HOST row of .unresolved-callees
(ns post-assoc-arm-swap-assoc-variadic-test
  "`(swap! a assoc k v & kvs)` -- assoc with three or more key/value pairs through `swap!`.

   Contract (Clojure `clojure.core/swap!` `(swap! atom f x y z & args)` = `(apply f @atom x y z args)` committed by a
   compare-and-set that retries when the atom changed under f; `assoc` `(assoc m k v & kvs)` with any number of pairs).

   DEFECT (measured by the L18 M6 agent, reproduced on the committed builder at f1f3ca7):
     printf '(def a (atom {:x 1}))\\n(println (swap! a assoc :a 1 :b 2 :c 3))\\n' > f.vs
     vs compile f.vs -o f.wasm
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 f.wasm
       -> RUN-TRIP form 1 vs.core/assoc-slab-arm
   CAUSE: program_runtime.vs `$sv_swapn` rewrote a `swap!` of five or more arguments with a static-name f and a plain
   atom read into `(reset! a (f (deref a) x y z ...))`. That (1) is a blind write -- no CAS retry (L07 C1) -- and (2) hands
   the link a DIRECT seven-argument `(assoc (deref a) :a 1 :b 2 :c 3)` that no per-arity row serves and the analyzer's
   wide-call nest never saw, so it links an undefined `vs.core/assoc-slab-arm` and traps. FIX: the rewrite is removed;
   the call reaches core.vs `prog--swap!--5..8` / `prog--swap!--&` (the CAS loop) and f is applied by `apply`'s spread.

   The deftests named `...-control` pass on the committed builder (the function-value paths were never broken); the
   rest are the red-first set: the file as a whole is WALLED there (one trap ends the program) and PASSES on the chain
   that carries the program_runtime.vs change."
  (:require [clojure.test :refer [deftest testing is]]))

;; ---- the defect: a direct swap! of 5+ arguments, f a static name ----

(deftest swap-assoc-three-pairs
  (let [a (atom {:x 1})
        r (swap! a assoc :a 1 :b 2 :c 3)]
    (is (= {:x 1 :a 1 :b 2 :c 3} r))
    (is (= 3 (get r :c)))
    (is (= 4 (count r)))
    (is (= {:x 1 :a 1 :b 2 :c 3} @a))))

(deftest swap-assoc-four-pairs
  (let [a (atom {:x 1})
        r (swap! a assoc :a 1 :b 2 :c 3 :d 4)]
    (is (= {:x 1 :a 1 :b 2 :c 3 :d 4} r))
    (is (= 5 (count @a)))))

(deftest swap-assoc-three-pairs-in-statement-position
  (let [a (atom {:x 1})]
    (swap! a assoc :a 1 :b 2 :c 3)
    (is (= {:x 1 :a 1 :b 2 :c 3} @a))))

(deftest swap-assoc-three-pairs-on-a-hash-map-atom
  (let [a (atom (into {} (map (fn [i] [i i]) (range 12))))
        r (swap! a assoc :z 1 :y 2 :x 3)]
    (is (= 15 (count r)))
    (is (= 3 (get r :x)))
    (is (= 11 (get r 11)))))

(deftest swap-assoc-three-pairs-on-a-vector-atom
  (let [a (atom [1 2 3])
        r (swap! a assoc 0 9 1 8 2 7)]
    (is (= [9 8 7] r))
    (is (= [9 8 7] @a))))

(deftest swap-assoc-three-pairs-in-a-def-and-in-a-fn
  (let [f (fn [m] (swap! m assoc :a 1 :b 2 :c 3))
        a (atom {})]
    (is (= {:a 1 :b 2 :c 3} (f a)))))

;; ---- the same family through swap!: conj and dissoc with three or more operands ----

(deftest swap-conj-four-items
  (let [a (atom [])]
    (is (= [1 2 3 4] (swap! a conj 1 2 3 4)))
    (is (= [1 2 3 4 5 6] (swap! a conj 5 6)))))

(deftest swap-dissoc-three-keys
  (let [a (atom {:a 1 :b 2 :c 3 :d 4})]
    (is (= {:d 4} (swap! a dissoc :a :b :c)))
    (is (= {:d 4} @a))))

(deftest swap-update-with-extra-args
  (let [a (atom {:n 1})]
    (is (= {:n 16} (swap! a update :n + 5 4 3 2 1)))))

;; ---- atomicity is kept: the CAS loop re-reads and re-applies f when the atom changed under it ----
;; (L07 C1's forcing shape at five operands and at ten: f performs a winning (reset! a 999) between the read and the CAS;
;; a CAS-retry swap! loses, re-reads 999, re-applies and ends at 1000; a read-apply-blind-write ends at 1)

(deftest swap-five-operands-retries
  (let [a (atom 0)]
    (swap! a (fn [old x y z] (do (reset! a 999) (+ old x y z))) 1 0 0)
    (is (= 1000 @a))))

(deftest swap-ten-operands-retries
  (let [a (atom 0)
        r (swap! a (fn [old & more] (do (reset! a 999) (+ old (apply + more)))) 1 0 0 0 0 0 0 0 0)]
    (is (= 1000 r))
    (is (= 1000 @a))))

(deftest swap-assoc-three-pairs-notifies-once-and-validates
  (let [a (atom {:x 1})
        seen (atom [])]
    (add-watch a :w (fn [k r o n] (swap! seen conj [o n])))
    (swap! a assoc :a 1 :b 2 :c 3)
    (is (= [[{:x 1} {:x 1 :a 1 :b 2 :c 3}]] @seen))
    (set-validator! a (fn [m] (< (count m) 5)))
    (is (thrown? Exception (swap! a assoc :d 4 :e 5)))
    (is (= 4 (count @a)))))

;; ---- controls: every function-value path (these were never broken) ----

(deftest apply-assoc-three-pairs-control
  (is (= {:x 1 :a 1 :b 2 :c 3} (apply assoc {:x 1} [:a 1 :b 2 :c 3]))))

(deftest fn-value-assoc-three-pairs-control
  (let [f assoc]
    (is (= {:x 1 :a 1 :b 2 :c 3} (f {:x 1} :a 1 :b 2 :c 3)))))

(deftest partial-assoc-three-pairs-control
  (is (= {:x 1 :a 1 :b 2 :c 3} ((partial assoc {:x 1} :a 1) :b 2 :c 3))))

(deftest swap-with-a-fn-wrapping-assoc-control
  (let [a (atom {:x 1})]
    (is (= {:x 1 :a 1 :b 2 :c 3} (swap! a (fn [m] (assoc m :a 1 :b 2 :c 3)))))))

(deftest apply-swap-assoc-three-pairs-control
  (let [a (atom {:x 1})]
    (is (= {:x 1 :a 1 :b 2 :c 3} (apply swap! a assoc [:a 1 :b 2 :c 3])))))

(deftest swap-assoc-one-and-two-pairs-control
  (let [a (atom {:x 1})]
    (is (= {:x 1 :a 1} (swap! a assoc :a 1)))
    (is (= {:x 1 :a 1 :b 2 :c 3} (swap! a assoc :b 2 :c 3)))))

(deftest apply-conj-dissoc-control
  (is (= [1 2 3 4 5] (apply conj [] [1 2 3 4 5])))
  (is (= {:d 4} (apply dissoc {:a 1 :b 2 :c 3 :d 4} [:a :b :c])))
  (let [c conj d dissoc]
    (is (= [1 2 3 4] (c [] 1 2 3 4)))
    (is (= {:d 4} (d {:a 1 :b 2 :c 3 :d 4} :a :b :c)))))
