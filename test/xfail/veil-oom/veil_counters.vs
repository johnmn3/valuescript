(ns veil-counters
  "Retire-counter deltas per row (see veil_row.vs): (js/kr.retire_counters) answers
   [list-n retired freed-now swept stale overflow ring-slots sweeps freed-mode2 refused].
   Prints the deltas that matter over 2000 writes, plus pages, so a leak can be attributed:
   retired not growing = the retire never queues (mark skip); freed/swept lagging retired =
   the sweep refuses; counters flat but pages growing = garbage outside the retire.")

(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [] (tmap 300 (fn [i] i)))
(defn pages [] (js/kr.memory_pages))
(defn bump [m i] (assoc m (mod i 300) i))
(defn ctr [] (let [c (js/kr.retire_counters)] [(nth c 1) (nth c 2) (nth c 3) (nth c 0) (nth c 4) (nth c 9)]))
(defn row [label a f!]
  (f! 500)
  (dotimes [i 50] (swap! a assoc 0 1))
  (js/kr.retire_sweep)
  (let [c0 (ctr) p0 (pages)]
    (f! 2000)
    (dotimes [i 50] (swap! a assoc 0 1))
    (js/kr.retire_sweep)
    (let [c1 (ctr)]
      (println label "d-retired:" (- (nth c1 0) (nth c0 0))
               "d-freed:" (- (nth c1 1) (nth c0 1))
               "d-swept:" (- (nth c1 2) (nth c0 2))
               "d-listn:" (- (nth c1 3) (nth c0 3))
               "d-stale:" (- (nth c1 4) (nth c0 4))
               "d-refused:" (- (nth c1 5) (nth c0 5))
               "pages:" (- (pages) p0)))))

(let [a (atom (table))]
  (row "assoc        " a (fn [n] (dotimes [i n] (swap! a assoc (mod i 300) i)))))
(let [a (atom (table))]
  (add-watch a :w (fn [_ _ _ _] nil))
  (row "assoc-watch  " a (fn [n] (dotimes [i n] (swap! a assoc (mod i 300) i)))))
(let [t (table) a (atom t)]
  (row "reset        " a (fn [n] (dotimes [i n] (reset! a (assoc t (mod i 300) i))))))
(let [a (atom (table))]
  (add-watch a :w (fn [_ _ _ _] nil))
  (row "closure-watch" a (fn [n] (dotimes [i n] (swap! a bump i)))))
(println "COUNTERS DONE")
