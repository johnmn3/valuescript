;; gaps: none · constraints: L17/C5
;; The refusal side of nth over a deftype (the unit that made `nth` answer an Indexed deftype's own nth, test-xfail/collections/
;; nth-indexed-deftype-test.vs): a deftype that does NOT implement clojure.lang.Indexed keeps nth's refusal — Clojure's
;; RT.nthFrom throws UnsupportedOperationException for it, with or without a not-found, and destructuring it as a vector is
;; the same refusal. A class that registers a method named `nth` for another interface is no Indexed: the same refusal.
;; The JVM answers every assertion below (OpenJDK 21.0.12.1, Clojure 1.12.0).
(ns nth-deftype-refusal-test
  (:require [clojure.test :refer [deftest is]]))

(deftype Plain [a b])
(deftype Seqy [a b]
  clojure.lang.Sequential)

(defn- kind-of [f]
  (try (f) :returned (catch UnsupportedOperationException e :unsupported) (catch Throwable e (class e))))

(deftest nth-of-a-deftype-that-is-not-indexed
  (is (= :unsupported (kind-of (fn [] (nth (Plain. 1 2) 0)))))
  (is (= :unsupported (kind-of (fn [] (nth (Plain. 1 2) 0 :nf)))))
  (is (= :unsupported (kind-of (fn [] (let [[x y] (Plain. 1 2)] [x y]))))))
