(ns veil-scalar2
  "Second bisect of the per-notify growth (see veil_scalar.vs): reset! notifies directly in
   prog-h-state-aset (no prog-h-state-tail try0), swap! notifies through the tail. Two watches
   on one atom separate per-notify cost from per-watch-call cost.")

(defn pages [] (js/kr.memory_pages))
(defn row [label a f!]
  (f! 500)
  (js/kr.retire_sweep)
  (dotimes [w 2]
    (let [p0 (pages)]
      (f! 4000)
      (println label "window" w "pages-delta:" (- (pages) p0) "per-write B:" (quot (* (- (pages) p0) 65536) 4000)))))

(let [a (atom 0)]
  (add-watch a :w (fn [_ _ _ _] nil))
  (row "reset-scalar-watch " a (fn [n] (dotimes [i n] (reset! a i)))))
(let [a (atom 0)]
  (add-watch a :w (fn [_ _ _ _] nil))
  (add-watch a :w2 (fn [_ _ _ _] nil))
  (row "inc-watch-x2       " a (fn [n] (dotimes [i n] (swap! a inc)))))
(let [a (atom 0)]
  (add-watch a :w (fn [_ _ _ _] nil))
  (row "cas-scalar-watch   " a (fn [n] (dotimes [i n] (compare-and-set! a @a (inc @a))))))
(println "SCALAR2 DONE")
