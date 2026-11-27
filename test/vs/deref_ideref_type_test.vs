(ns deref-ideref-type-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A deftype implementing clojure.lang.IDeref answers deref through its own deref method, as Clojure's deref calls
;; .deref() on an IDeref (clojure.core/deref: `(instance? clojure.lang.IDeref ref) (.deref ^clojure.lang.IDeref ref)`).
;; The same shape as get's ILookup valAt and count's Counted count (vs.core prog-h-iface-method).
;;
;; MEASURED before (landing lane, 2026-11-26 8:2x PM ET): on pairs 7c781f158d7e89af (CP26) and ff5e48959672d77b
;; (CP30), both engines, `(deref (D. 42))` of such a type threw ClassCastException "deref: not an atom or volatile";
;; so did eve.thread's Future, an eve host-deftype with clojure.lang.IDeref (`(vs.thread/deref (vs.thread/future 42))`).
;; Every assertion here holds on JVM Clojure 1.12.

(deftype Box [x]
  clojure.lang.IDeref
  (deref [_] x))

(deftype Counter [state]
  clojure.lang.IDeref
  (deref [_] (* 2 @state)))

(deftype Plain [x])

(deftest ideref-type-derefs-through-its-method
  (testing "deref and @ of an IDeref deftype call its deref"
    (is (= 42 (deref (Box. 42))))
    (is (= 42 @(Box. 42)))
    (is (= [1 2] @(Box. [1 2])))
    (is (nil? @(Box. nil))))
  (testing "the method body runs at each deref"
    (let [a (atom 1) c (Counter. a)]
      (is (= 2 @c))
      (reset! a 5)
      (is (= 10 @c)))))

(deftest deref-of-other-values-unchanged
  (testing "atoms, volatiles, delays still deref as before"
    (is (= 3 @(atom 3)))
    (is (= 4 @(volatile! 4)))
    (is (= 5 @(delay 5))))
  (testing "a deftype without IDeref still throws ClassCastException"
    (is (= :threw (try (deref (Plain. 1)) (catch ClassCastException _ :threw)))))
  (testing "deref of nil still throws NullPointerException"
    (is (= :npe (try (deref nil) (catch NullPointerException _ :npe))))))
