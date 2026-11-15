(ns defprotocol-excluded-core-test
  "defprotocol's expansion names clojure.core's functions as syntax-quote would (macros.vs -core-sym): a namespace
   that excludes a core name and defines its own — eve's coll/protocols adapter, eve.core, excludes seq, first, rest,
   contains?, object-array … and defines seq after its protocols — still compiles and dispatches. MEASURED before the
   fix (eve-residence-unfuck, 2026-10-28): any defprotocol followed by (defn seq …) in such a namespace refused,
   `X 2 0 1505 Unable to resolve symbol: seq in this context` — the satisfies? predicate's bare `seq` resolved to the
   namespace's own seq, not yet defined."
  (:refer-clojure :exclude [seq first rest contains? object-array])
  (:require [clojure.test :refer [deftest is testing]]))

(defprotocol ISeqable (-seq [o]))

(extend-protocol ISeqable
  nil (-seq [_] nil)
  Object (-seq [o] (clojure.core/seq o)))

(defn seq [o] (-seq o))
(defn first [o] (clojure.core/first (seq o)))
(defn rest [o] (clojure.core/rest (seq o)))
(defn contains? [c k] (clojure.core/contains? c k))
(defn object-array [n] (clojure.core/object-array n))

(deftest a-protocol-beside-excluded-core-names
  (testing "the namespace's own seq, defined after the protocol, answers through it"
    (is (= [1 2 3] (vec (seq [1 2 3]))))
    (is (nil? (seq nil)))
    (is (= 1 (first [1 2 3])))
    (is (= [2 3] (vec (rest [1 2 3])))))
  (testing "satisfies? — the predicate the expansion writes — walks the protocol's table"
    (is (satisfies? ISeqable [1]))
    (is (satisfies? ISeqable nil))))
