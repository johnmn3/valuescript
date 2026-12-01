;; museum c16 (unshared atom) by hand — perf-C (2026-12-01): each exhibit's run as written, then the SAME statements with
;; (1) the atoms as loop locals carried through doseq's own walk (seq), and (2) that plus the range walked as a counting
;; loop (the cursor over a range: start + i * step). The answers must be the same; rows are ns and allocations a unit.
(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))
;; ── atom_counter
(defn counter-w [n]
  (let [total (atom 0) odd (atom 0)]
    (doseq [i (range n)]
      (swap! total + (mod (* i 7919) 1000))
      (when (odd? i) (swap! odd inc)))
    [@total @odd]))
(defn counter-1 [n]
  (loop [s (seq (range n)) total 0 odd 0]
    (if s
      (let [i (first s)
            total (+ total (mod (* i 7919) 1000))
            odd (if (odd? i) (inc odd) odd)]
        (recur (next s) total odd))
      [total odd])))
(defn counter-2 [n]
  (loop [i 0 total 0 odd 0]
    (if (< i n)
      (let [total (+ total (mod (* i 7919) 1000))
            odd (if (odd? i) (inc odd) odd)]
        (recur (inc i) total odd))
      [total odd])))
;; ── atom_vec_conj
(defn vconj-w [n]
  (let [hits (atom []) last-seen (atom nil)]
    (doseq [i (range n)]
      (let [x (mod (* i 2654435761) 1000003)]
        (when (< (mod x 100) 3) (swap! hits conj x))
        (reset! last-seen x)))
    [(count @hits) (reduce + @hits) @last-seen]))
(defn vconj-2 [n]
  (let [[hits last-seen]
        (loop [i 0 hits [] last-seen nil]
          (if (< i n)
            (let [x (mod (* i 2654435761) 1000003)
                  hits (if (< (mod x 100) 3) (conj hits x) hits)
                  last-seen x]
              (recur (inc i) hits last-seen))
            [hits last-seen]))]
    [(count hits) (reduce + hits) last-seen]))
;; ── atom_map_accum
(defn maccum-w [n]
  (let [acc (atom {})]
    (doseq [i (range n)]
      (swap! acc update (mod (* i 31) 101) (fnil + 0) i))
    (let [m @acc]
      [(count m) (reduce + (vals m)) (get m 7)])))
(defn maccum-2 [n]
  (let [m (loop [i 0 acc {}]
            (if (< i n)
              (recur (inc i) (update acc (mod (* i 31) 101) (fnil + 0) i))
              acc))]
    [(count m) (reduce + (vals m)) (get m 7)]))
(defn row [nm f n]
  (f 1000)
  (let [[r a t] (measure #(f n))]
    (println "ROW" nm "ns/unit" (/ (double t) n) "allocs/unit" (/ (double a) n) "=" (pr-str r))))
(let [n 100000]
  (println "SAME?" (= (counter-w 5000) (counter-1 5000) (counter-2 5000)) (= (vconj-w 5000) (vconj-2 5000)) (= (maccum-w 5000) (maccum-2 5000)))
  (row "atom_counter as written" counter-w n)
  (row "atom_counter atoms as loop locals, doseq's seq walk" counter-1 n)
  (row "atom_counter loop locals + the range counted" counter-2 n)
  (row "atom_vec_conj as written" vconj-w n)
  (row "atom_vec_conj loop locals + the range counted" vconj-2 n)
  (row "atom_map_accum as written" maccum-w (quot n 2))
  (row "atom_map_accum loop locals + the range counted" maccum-2 (quot n 2))
  (println "DONE"))
