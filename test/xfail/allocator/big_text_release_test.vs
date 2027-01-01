;; big_text_release_test.vs: A TEXT THAT IS LET GO GIVES ITS MEMORY BACK, whatever its size. A compiled program takes a text
;; over 983,040 B as whole 1 MB regions with no page header, so nothing can count its holders and it stays until the
;; program ends (docs/memory-model.md, KNOWN LIMIT). A loop that slices such a text, or calls str/index-of on it with a
;; start (which copies the rest of the text), grows by the text at every call; the same loop over a text under the limit
;; does not grow.
;; gaps: BIG-TEXT-1
(ns big-text-release-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.memstat :as m]))

(defn- text [n] (loop [t "abcdefgh"] (if (< (count t) n) (recur (str t t)) t)))
(defn- regions [] (:regions-claimed (m/snapshot)))
(defn- grown "the 1 MB regions 100 calls of f take and do not give back" [f]
  (let [before (regions)] (dotimes [i 100] (f i)) (- (regions) before)))

(deftest a-text-under-the-limit-comes-back
  (let [t (text 524288)]
    (is (> 10 (grown (fn [i] (count (subs t i))))) "subs")
    (is (> 10 (grown (fn [i] (str/index-of t "h" i)))) "index-of with a start")))

(deftest a-text-over-the-limit-comes-back
  (let [t (text 1048576)]
    (is (> 10 (grown (fn [i] (count (subs t i))))) "subs")
    (is (> 10 (grown (fn [i] (str/index-of t "h" i)))) "index-of with a start")))
