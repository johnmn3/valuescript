(ns veil-row2
  "Bisect of the watch-associated leak (see veil_row.vs): rows assoc-watch-removed (watch present
   only during warm-up), assoc-watch-other (watch on a different atom), assoc-validator (closure
   validator, no watch), reset (unwatched), assoc-watch-deref (watch + a deref per write).")

(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [] (tmap 300 (fn [i] i)))
(defn pages [] (js/kr.memory_pages))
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
  (add-watch a :w (fn [_ _ _ _] nil))
  (dotimes [i 500] (swap! a assoc (mod i 300) i))
  (remove-watch a :w)
  (windows! "assoc-watch-removed" a (fn [n] (dotimes [i n] (swap! a assoc (mod i 300) i)))))
(let [a (atom (table))
      b (atom 0)]
  (add-watch b :w (fn [_ _ _ _] nil))
  (windows! "assoc-watch-other  " a (fn [n] (dotimes [i n] (swap! a assoc (mod i 300) i)))))
(let [a (atom (table))]
  (set-validator! a (fn [v] true))
  (windows! "assoc-validator    " a (fn [n] (dotimes [i n] (swap! a assoc (mod i 300) i)))))
(let [t (table)
      a (atom t)]
  (windows! "reset              " a (fn [n] (dotimes [i n] (reset! a (assoc t (mod i 300) i))))))
(let [a (atom (table))]
  (add-watch a :w (fn [_ _ _ _] nil))
  (windows! "assoc-watch-deref  " a (fn [n] (dotimes [i n] (swap! a assoc (mod i 300) i) @a))))
(println "ROWS2 DONE")
