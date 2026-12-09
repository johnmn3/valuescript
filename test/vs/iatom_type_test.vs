(ns iatom-type-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A deftype implementing clojure.lang.IAtom / IAtom2 answers reset!, swap!, compare-and-set!, swap-vals! and
;; reset-vals! through its own methods, as Clojure's do: clojure.core/reset! is `(.reset ^clojure.lang.IAtom atom
;; newval)`, swap! `.swap` (f, f x, f x y, f x y args), compare-and-set! `.compareAndSet`, swap-vals! `.swapVals` and
;; reset-vals! `.resetVals` of clojure.lang.IAtom2. The same shape as deref's IDeref arm (deref_ideref_type_test.vs;
;; vs.core prog-h-iface-method) — vs.core prog-h-iatom.
;;
;; MEASURED before (2026-12-08, pair 919a8118, wasmtime leg): (reset! w {:big 4294967296}) of eve.net.atom's NetAtom,
;; a host-deftype implementing clojure.lang.IAtom, threw its cast error and ended the program
;; (docs/receipts/2026-12-04-maintenance/rerun251.txt:215 the same); the rows took the kernel's ATOM blocks only
;; (core.vs -atom-check!, and rt-atom-peek in prog-h-state-swap-loop! / commit-loop!). Every assertion here holds on
;; JVM Clojure 1.12.

(deftype Cell [state log]
  clojure.lang.IDeref
  (deref [_] @state)
  clojure.lang.IAtom
  (swap [_ f] (swap! log conj :swap) (swap! state f))
  (swap [_ f x] (swap! log conj :swap) (swap! state f x))
  (swap [_ f x y] (swap! log conj :swap) (swap! state f x y))
  (swap [_ f x y args] (swap! log conj :swap) (apply swap! state f x y args))
  (compareAndSet [_ o n] (swap! log conj :cas) (compare-and-set! state o n))
  (reset [_ v] (swap! log conj :reset) (reset! state v))
  clojure.lang.IAtom2
  (swapVals [_ f] (swap! log conj :swap-vals) (swap-vals! state f))
  (swapVals [_ f x] (swap! log conj :swap-vals) (swap-vals! state f x))
  (swapVals [_ f x y] (swap! log conj :swap-vals) (swap-vals! state f x y))
  (swapVals [_ f x y args] (swap! log conj :swap-vals) (apply swap-vals! state f x y args))
  (resetVals [_ v] (swap! log conj :reset-vals) (reset-vals! state v)))

(deftype Plain [x])

(def ^:private logs (atom {}))
(defn cell [k v] (let [log (atom [])] (swap! logs assoc k log) (Cell. (atom v) log)))
(defn calls [k] @(get @logs k))

(deftest reset-of-an-iatom-type
  (let [c (cell :r 0)]
    (is (= 5 (reset! c 5)))
    (is (= 5 @c))
    (is (= {:big 4294967296} (reset! c {:big 4294967296})))
    (is (= {:big 4294967296} @c))
    (is (= [:reset :reset] (calls :r)))))

(deftest swap-of-an-iatom-type
  (testing "each arity, value position: (f) (f x) (f x y) (f x y & args)"
    (let [c (cell :s1 0)]
      (is (= 1 (swap! c inc)))
      (is (= 2 (swap! c (fn [v] (+ v 1)))))
      (is (= 3 (swap! c + 1)))
      (is (= 6 (swap! c + 1 2)))
      (is (= 12 (swap! c + 1 2 3)))
      (is (= 22 (swap! c + 1 2 3 4)))
      (is (= 22 @c))
      (is (= [:swap :swap :swap :swap :swap :swap] (calls :s1)))))
  (testing "statement position: a known fn, an unknown fn, a known fn with operands"
    (let [c (cell :s2 0)]
      (swap! c inc)
      (swap! c (fn [v] (* v 10)))
      (swap! c + 1 2)
      (is (= 13 @c))
      (is (= [:swap :swap :swap] (calls :s2)))))
  (testing "swap! as a value and through apply"
    (let [c (cell :s3 1)
          s swap!]
      (is (= 2 (s c inc)))
      (is (= 5 (apply swap! c + [1 2])))
      (is (= 9 (apply swap! c + 1 [1 2])))
      (is (= 9 @c)))))

(deftest compare-and-set-of-an-iatom-type
  (let [c (cell :c :a)]
    (is (true? (compare-and-set! c :a :b)))
    (is (= :b @c))
    (is (false? (compare-and-set! c :a :c)))
    (is (= :b @c))
    (is (= [:cas :cas] (calls :c)))))

(deftest swap-vals-and-reset-vals-of-an-iatom2-type
  (let [c (cell :v 0)]
    (is (= [0 1] (swap-vals! c inc)))
    (is (= [1 3] (swap-vals! c + 2)))
    (is (= [3 5] (swap-vals! c + 1 1)))
    (is (= [5 8] (swap-vals! c + 1 1 1)))
    (is (= [8 :z] (reset-vals! c :z)))
    (is (= :z @c))
    (is (= [:swap-vals :swap-vals :swap-vals :swap-vals :reset-vals] (calls :v)))))

(deftest atoms-and-other-values-unchanged
  (testing "a kernel atom takes the rows as before"
    (let [a (atom 0)]
      (is (= 1 (swap! a inc)))
      (is (= :k (reset! a :k)))
      (is (true? (compare-and-set! a :k :m)))
      (is (= [:m :n] (swap-vals! a (fn [_] :n))))
      (is (= [:n 0] (reset-vals! a 0)))
      ;; swap-vals! as a value past three args: its spread row (core.vs prog-h-hof-spreadkind2, kind 27)
      (is (= [0 3] (apply swap-vals! a + 1 1 [1])))
      (is (= [3 7] (apply swap-vals! a + [1 1 1 1])))))
  (testing "a value that is no atom and implements no IAtom still throws ClassCastException"
    (is (thrown? ClassCastException (reset! (Plain. 1) 2)))
    (is (thrown? ClassCastException (swap! (Plain. 1) inc)))
    (is (thrown? ClassCastException (swap! (Plain. 1) + 1 2 3)))
    (is (thrown? ClassCastException (compare-and-set! (Plain. 1) 1 2)))
    (is (thrown? ClassCastException (swap-vals! (Plain. 1) inc)))
    (is (thrown? ClassCastException (reset-vals! (Plain. 1) 2)))
    (is (thrown? ClassCastException (reset! {:a 1} 2))))
  (testing "nil: clojure.core/swap! is (.swap ^IAtom atom f), a method call on null — NullPointerException on the JVM"
    (is (thrown? NullPointerException (swap! nil inc)))
    (is (thrown? NullPointerException (reset! nil 1)))))
