(ns future-done
  "L13 C2 (mesh): `future-done?` answers whether the body is done; `deref` blocks until it is. A 200 ms body on a
   worker: not done at once, then the value, then done. Expected: done= [false :x true] (Clojure Future.isDone/get)."
  (:require [vs.thread]))
(let [f (future (Thread/sleep 200) :x)
      before (and (future-done? f) (realized? f))
      v @f
      after (and (future-done? f) (realized? f))]
  (println "done=" (pr-str [before v after])))
