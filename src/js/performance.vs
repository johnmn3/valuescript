(ns js.performance
  "js.performance — performance.now (CLJSJ; docs/cljs-compat/design.md §5): milliseconds since the program started,
   with the monotonic clock's resolution (System/nanoTime)." {:vs/lang true}
  (:require [vs.cljs :as j]))

(def -origin (System/nanoTime))

(def performance
  (j/register-global! "performance"
    (j/make-box "js.Performance"
      [["now" (fn [& _] (/ (double (- (System/nanoTime) -origin)) 1000000))]
       ["timeOrigin" (j/now-ms)]])))
