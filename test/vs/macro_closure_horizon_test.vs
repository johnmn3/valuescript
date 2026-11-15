(ns macro-closure-horizon-test
  "The macro evaluator runs a closure under the horizon of the point that DEFINES it, as Clojure does: a body sees the
   names its definition could see, whoever calls it. eve's shape (eve-residence-unfuck, KE-3 types, cycle f): eve.types'
   hooks hold anonymous fns naming translate-protos, called at expansion by eve.deftype-proto.sio/eve-type, defined
   BEFORE eve.types — under the caller's horizon the name was invisible: `macroexpand: Unable to resolve symbol:
   translate-protos in this context`. ke2's D2 / D2-v2 (the captures in one ctx vector), carried to main."
  (:require [clojure.test :refer [deftest is testing]]))

(defn call-it [f] (f))
(defn later-fn [] 42)
(defn make-closure [] (fn [] (later-fn)))
(defmacro via-earlier-caller [] (call-it (make-closure)))

(defn make-letfn [] (letfn [(g [] (later-fn))] g))
(defmacro via-earlier-caller-letfn [] (call-it (make-letfn)))

(deftest a-closure-sees-its-definitions-names
  (testing "a fn value made after later-fn, called at expansion through call-it (defined before later-fn)"
    (is (= 42 (via-earlier-caller))))
  (testing "the same through a letfn"
    (is (= 42 (via-earlier-caller-letfn)))))
