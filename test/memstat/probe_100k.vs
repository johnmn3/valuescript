;; vs-test-timeout: 240   (measured 2026-10-30 on the shipped pair 84f500c1: rc 0, 119.3 s wall — compile and run)
;; U0.5's probe (model-migration plan §14.5, live bytes per class): the plan row's source, with one reshape —
;; `def m1` is `defonce m1`. A plain `def` init that vs.analyzer's macro-time evaluator accepts (mx-evaluable?) runs AT
;; COMPILE TIME (mx-capture-def!), through the evaluator's flat-map mx-assoc: 100,000 keys are quadratic and the compile
;; frees nothing, so it filled the 2 GiB slab and trapped (rc 134; STATUS 2026-10-30 11:10 AM). defonce's init,
;; (vs.core/prog-h-defonce (var m1) (fn [] …)), is not evaluable at `var`, so it runs once at load: the same value,
;; the same var.
(ns probe.memstat (:require [vs.memstat :as m]))
(def before (m/classes))
(defonce m1 (reduce (fn [acc i] (assoc acc i (* i 2))) {} (range 100000)))
(println (count m1) before (m/classes) (m/c15))
