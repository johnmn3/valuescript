;; p_form_local_task — a CORRECTNESS probe, not a soak (no SOAK lines): a top-level form builds a map and a vector, holds
;; them in locals, runs three task units (rt-unit-begin / rt-unit-end, task-run!'s shape), writes an atom (a won write
;; sweeps what the units' closes released), churns, then reads its locals. Expected `50 v5 v49 40 w7 w39`.
;; MEASURED (memory-leak-hunt 2026-10-20): the committed builder answers it; the base builders (F-L04-1 + F-L04-3, never
;; landed) trap (gen-0) or throw a NullPointerException (gen-1); the first fix builder answered `94 5 49 100 7 39` — the
;; task's close also closed the bottom frame (F-L04-3) and released the running form's locals, which no root shows.
(ns p-form-local-task)
(defn mk [] (into {} (map (fn [i] [i (str "v" i)]) (range 50))))
(defn go []
  (let [m (mk)
        v (vec (map (fn [i] (str "w" i)) (range 40)))]
    (dotimes [r 3]
      (let [u (vs.core/rt-unit-begin)]
        (count (vec (range 100)))
        (vs.core/rt-unit-end u)))
    (let [a (atom 0)] (dotimes [i 4] (swap! a inc)))
    (dotimes [i 2000] (count (str "x" i (vec (range 5)))))
    (println (count m) (get m 5) (get m 49) (count v) (nth v 7) (nth v 39))))
(go)
