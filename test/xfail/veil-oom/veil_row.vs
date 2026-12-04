(ns veil-row
  "Slope probe (see veil_oom_probe.vs): each row runs 500 warm-up writes then three windows of
   2000 writes on a fresh 300-entry-map atom, printing (js/kr.memory_pages) delta per window.
   A reclaiming row's windows fall toward ~0 as allocator/ledger high-water settles; a leaking
   row's windows stay level. Rows: assoc, assoc-watch, closure, closure-watch, reset-watch.")

(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [] (tmap 300 (fn [i] i)))
(defn pages [] (js/kr.memory_pages))
(defn bump [m i] (assoc m (mod i 300) i))
(defn windows! [label a f!]
  (f! 500)
  (dotimes [i 50] (swap! a assoc 0 1))
  (js/kr.retire_sweep)
  (dotimes [w 3]
    (let [p0 (pages)]
      (f! 2000)
      (println label "window" w "pages-delta:" (- (pages) p0))))
  (println label "abs-pages:" (pages)))

(let [a (atom (table))]
  (windows! "assoc        " a (fn [n] (dotimes [i n] (swap! a assoc (mod i 300) i)))))
(let [a (atom (table))]
  (add-watch a :w (fn [_ _ _ _] nil))
  (windows! "assoc-watch  " a (fn [n] (dotimes [i n] (swap! a assoc (mod i 300) i)))))
(let [a (atom (table))]
  (windows! "closure      " a (fn [n] (dotimes [i n] (swap! a bump i)))))
(let [a (atom (table))]
  (add-watch a :w (fn [_ _ _ _] nil))
  (windows! "closure-watch" a (fn [n] (dotimes [i n] (swap! a bump i)))))
(let [t (table)
      a (atom t)]
  (add-watch a :w (fn [_ _ _ _] nil))
  (windows! "reset-watch  " a (fn [n] (dotimes [i n] (reset! a (assoc t (mod i 300) i))))))
(println "ROWS DONE")
