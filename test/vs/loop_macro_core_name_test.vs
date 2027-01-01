;; loop_macro_core_name_test.vs: a macro called inside a loop is handed its arguments as they are written, the name of a core
;; function among them. Until landing #30 the rewrite that reads a core function once, before the loop (analyzer.vs
;; h8-loop-site), went into the macro's arguments before the macro ran, and `keep` reached it as `keep__h8`: a macro that makes
;; a name of its argument made another one, and a field read by such a macro answered nil and said nothing. The loops stand in
;; functions of their own: written inside `is` they were right before too.
(ns loop-macro-core-name-test
  (:require [clojure.test :refer [deftest is]]))

(defmacro spelled "its argument's name, as the macro reads it" [f] (name f))
(defmacro field [x f] (list (symbol (str ".-" (name f))) x))
(deftype Log [inner log keep])

(defn core-name-in-a-loop [n] (loop [i 0] (if (< i n) (recur (inc i)) (spelled keep))))
(defn other-name-in-a-loop [n] (loop [i 0] (if (< i n) (recur (inc i)) (spelled log))))
(defn innermost-keep [x0] (loop [x x0] (if (instance? Log (field x inner)) (recur (field x inner)) (field x keep))))
(defn innermost-keep-read-directly [x0] (loop [x x0] (if (instance? Log (.-inner x)) (recur (.-inner x)) (.-keep x))))
(def two-deep (Log. (Log. 1 2 3) 5 6))

(deftest outside-a-loop-and-other-names
  (is (= "keep" (spelled keep)))
  (is (= "log" (other-name-in-a-loop 1)))
  (is (= 3 (innermost-keep-read-directly two-deep))))

(deftest a-macro-in-a-loop-reads-the-name-as-written
  (is (= "keep" (core-name-in-a-loop 1))))

(deftest a-field-read-through-a-macro-in-a-loop
  (is (= 3 (innermost-keep two-deep))))
