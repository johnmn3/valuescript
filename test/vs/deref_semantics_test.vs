(ns deref-semantics-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Deref semantics in WASM: no `$` needed.
;;
;; In VSv1 (JS), deref deserialized the entire atom value from the slab into
;; JS objects. The `$` macro was needed to avoid full deserialization and to
;; prevent EVE refs from escaping (which would pin slab memory).
;;
;; In WASM, deref just returns a 256-byte ExtCID pointer. The value stays in
;; the slab. There is no separate JS heap to copy into. A "leaked reference"
;; is just an integer offset into the slab — which is already the runtime's
;; memory.

(deftest deref-is-pointer-not-copy
  (testing "repeated derefs don't allocate"
    (let [a (atom {:x 1 :y 2 :z 3})
          before (js/kr.alloc_c15_audit)
          _ (dotimes [_ 100] (deref a))
          after (js/kr.alloc_c15_audit)
          allocated (- (nth after 2) (nth before 2))]
      (is (<= allocated 10)
        "100 derefs should allocate ~0 new bytes"))))

(deftest deref-hold-across-swap
  (testing "holding old version across swap doesn't leak"
    (let [a (atom {:a 1})
          old-val (deref a)
          _ (dotimes [i 100] (swap! a assoc :b i))
          before (js/kr.alloc_c15_audit)
          _ (dotimes [i 100] (swap! a assoc :c i))
          after (js/kr.alloc_c15_audit)
          allocated (- (nth after 2) (nth before 2))]
      (is (< allocated 100000)
        "100 swaps should not allocate unbounded memory"))))

(deftest nested-access-no-materialize
  (testing "nested access doesn't deserialize entire tree"
    (let [big-map (into {} (map (fn [i] [i (str "value-" i)]) (range 100)))
          a (atom big-map)
          before (js/kr.alloc_c15_audit)
          _ (dotimes [_ 100] (get (deref a) 42))
          after (js/kr.alloc_c15_audit)
          allocated (- (nth after 2) (nth before 2))]
      (is (< allocated 10000)
        "nested access should read from slab, not deserialize"))))
