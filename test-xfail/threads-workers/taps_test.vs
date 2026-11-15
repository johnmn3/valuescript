;; gaps: T17 · constraints: C16
;;
;; Clojure's taps (clojure.core/add-tap, tap>, remove-tap): `tap>` hands its value to every tap added and answers true;
;; a tap that throws does not stop the others; `remove-tap` takes a tap out; adding a tap twice adds it once (the tapset
;; is a set). On one thread the tap runs before `tap>` returns. The mesh half (four workers' `tap>` reach main's tap) is
;; vs/wasm-threads/tests/progs/tap_relay.vs under run.py.
(ns taps-test
  "L05 C16: taps on one thread."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest tap-reaches-the-tap
  (let [seen (atom [])
        t (fn [v] (swap! seen conj v))]
    (testing "add-tap answers nil; tap> answers true and reaches the tap"
      (is (nil? (add-tap t)))
      (is (true? (tap> 1)))
      (is (= [1] @seen)))
    (testing "adding the same tap again adds it once"
      (add-tap t)
      (tap> 2)
      (is (= [1 2] @seen)))
    (testing "a tap that throws does not stop the others"
      (let [bad (fn [_] (throw (ex-info "tap-boom" {})))]
        (add-tap bad)
        (is (true? (tap> 3)))
        (is (= [1 2 3] @seen))
        (remove-tap bad)))
    (testing "remove-tap takes the tap out"
      (is (nil? (remove-tap t)))
      (tap> 4)
      (is (= [1 2 3] @seen)))))
