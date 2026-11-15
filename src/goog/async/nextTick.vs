(ns goog.async.nextTick
  "goog.async.nextTick — runs a function soon, after the current task (CLJSJ; docs/cljs-compat/design.md §5): a
   microtask in vs.cljs's loop. CLJS calls it as (goog.async.nextTick f): the global path goog.async.nextTick." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn nextTick [f & _] (j/queue-microtask! f))
(j/register-global! "goog.async.nextTick" (fn [& a] (j/queue-microtask! (first a))))
