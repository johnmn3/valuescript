(ns m6-closure-shapes
  "M6: generic closure dispatch on workers. Futures whose bodies close over
   varied shapes must all dispatch correctly and match the serial
   (untransformed) result. DESIGN.md documents the worker's closure dispatch
   as restricted (magic-number checks for 'cloc', 'clo ', etc.); shapes
   outside that set throw on the worker."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn multi-arity ([x] x) ([x y] (+ x y)))
(let [r1 (thread-join (thread-future (fn [] (multi-arity 1 2))))
      r2 (let [a 10 b 20 c 30]
           (thread-join (thread-future (fn [] (+ a (+ b c))))))
      r3 (let [coll [1 2 3]]
           (thread-join (thread-future (fn [] (reduce + coll)))))
      r4 (let [f (fn [x] (* x x))]
           (thread-join (thread-future (fn [] (f 7)))))]
  (println "r1=" r1 "r2=" r2 "r3=" r3 "r4=" r4))
