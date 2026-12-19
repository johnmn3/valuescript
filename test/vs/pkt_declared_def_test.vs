(ns pkt-declared-def-test
  "THE DECLARED DEF (analyzer.vs vs-def-core, 2026-12-19): a def whose only earlier def is a `declare` takes no
   metadata statement — its metadata is its module's leaf, read when asked — unless the unit took the name's Var
   between the two, in which case it keeps the statement, so a watch put on the declared var sees the def. Before, a
   declared name's def always took the statement: the corpus's 2,603 forward-declared functions each ran one at
   start-up and the core kept every one of them (the core of pair ccbf9e7cf22da3de: 40,193,693 B)."
  (:require [clojure.test :refer [deftest is]]))

(declare later plain)
(defn later "the doc of later" [x] (inc x))
(def plain 7)

(declare watched)
(def seen (atom 0))
(add-watch #'watched :k (fn [_ _ _ _] (swap! seen inc)))
(defn watched "the doc of watched" [x] (dec x))

(deftest a-declared-defs-metadata-is-its-defs-own
  (is (= "the doc of later" (:doc (meta #'later))))
  (is (= '([x]) (:arglists (meta #'later))))
  (is (= 'later (:name (meta #'later))))
  (is (nil? (:declared (meta #'later))))
  (is (= 2 (later 1)))
  (is (= 2 (@#'later 1))))

(deftest a-declared-value-def-reads-its-value-and-is-no-longer-declared
  (is (= 7 plain))
  (is (= 7 @#'plain))
  (is (nil? (:declared (meta #'plain))))
  (is (= 'plain (:name (meta #'plain)))))

(deftest a-watch-on-a-declared-var-sees-its-def
  (is (= 1 @seen))
  (is (= "the doc of watched" (:doc (meta #'watched))))
  (is (= 0 (watched 1))))
