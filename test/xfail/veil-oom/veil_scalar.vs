(ns veil-scalar
  "Isolate the per-notify growth (see veil_counters.vs): scalar atoms have no version residue,
   so any steady growth over N writes is machinery/notify garbage. Rows: inc-watch (scalar,
   watch, known fn), inc (scalar, no watch), id-watch (300-map, watch, closure returning its
   argument unchanged -- no residue, no retire candidates), id-watch-removed (same, watch
   removed after warm-up).")

(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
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
  (row "inc-watch        " a (fn [n] (dotimes [i n] (swap! a inc)))))
(let [a (atom 0)]
  (row "inc              " a (fn [n] (dotimes [i n] (swap! a inc)))))
(let [a (atom (tmap 300 (fn [i] i)))]
  (add-watch a :w (fn [_ _ _ _] nil))
  (row "id-watch         " a (fn [n] (dotimes [i n] (swap! a (fn [s] s))))))
(let [a (atom (tmap 300 (fn [i] i)))]
  (add-watch a :w (fn [_ _ _ _] nil))
  (dotimes [i 500] (swap! a (fn [s] s)))
  (remove-watch a :w)
  (row "id-watch-removed " a (fn [n] (dotimes [i n] (swap! a (fn [s] s))))))
(println "SCALAR DONE")
