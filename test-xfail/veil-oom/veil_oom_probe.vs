(ns veil-oom-probe
  "Veil OOM probe (coordinator unit `veil-oom-fix`): a watched atom whose swap fns are program
   closures leaks the replaced version's residue on every swap (core.vs prog-h-state-swap-loop! retires
   nothing). Measures (js/kr.memory_pages) growth per arm after a settle, on a nested state shaped like
   Veil's appState ({:tree <300-entry map> :n k}); the swap changes one key inside the tree per write, so
   each write's residue is one HAMT path copy. Arms: A watched + defn swap fn (the Veil shape), B the
   same unwatched, C watched + known-fn (assoc) statement swaps on the table itself, D watched + reset!
   churn, E watched + value-position defn swaps. C and D are the controls: they retire today.
   Run: bin/vs run test-xfail/veil-oom/veil_oom_probe.vs (from vs/).")

(defn table [n] (zipmap (range n) (range n)))
(defn pages [] (js/kr.memory_pages))
(defn bump-tree [s i] (assoc s :tree (assoc (:tree s) (mod i 300) i)))
(defn settle! [a]
  ;; known-fn statement swaps (each sweeps) + an explicit sweep: flushes every retire the protocol queued
  (dotimes [i 50] (swap! a assoc 0 1))
  (js/kr.retire_sweep)
  0)
(defn report [label p0] (println label "pages-delta:" (- (pages) p0)))

(let [watch-count (volatile! 0)
      a (atom {:tree (table 300) :n 0})]
  (add-watch a :w (fn [_ _ _ _] (vswap! watch-count inc)))
  (dotimes [i 500] (swap! a bump-tree i))
  (settle! a)
  (let [p0 (pages)]
    (dotimes [i 3000] (swap! a bump-tree i))
    (settle! a)
    (report "ARM-A watched, defn swaps (statement):" p0)
    (println "ARM-A watch invocations:" @watch-count)))

(let [a (atom {:tree (table 300) :n 0})]
  (dotimes [i 500] (swap! a bump-tree i))
  (settle! a)
  (let [p0 (pages)]
    (dotimes [i 3000] (swap! a bump-tree i))
    (settle! a)
    (report "ARM-B unwatched, defn swaps (statement):" p0)))

(let [a (atom (table 300))]
  (add-watch a :w (fn [_ _ _ _] nil))
  (dotimes [i 500] (swap! a assoc (mod i 300) i))
  (settle! a)
  (let [p0 (pages)]
    (dotimes [i 3000] (swap! a assoc (mod i 300) i))
    (settle! a)
    (report "ARM-C watched, assoc swaps (statement):" p0)))

(let [t (table 300)
      a (atom t)]
  (add-watch a :w (fn [_ _ _ _] nil))
  (dotimes [i 500] (reset! a (assoc t (mod i 300) i)))
  (settle! a)
  (let [p0 (pages)]
    (dotimes [i 3000] (reset! a (assoc t (mod i 300) i)))
    (settle! a)
    (report "ARM-D watched, reset! churn:" p0)))

(let [a (atom {:tree (table 300) :n 0})]
  (add-watch a :w (fn [_ _ _ _] nil))
  (dotimes [i 500] (let [v (swap! a bump-tree i)] nil))
  (settle! a)
  (let [p0 (pages)]
    (dotimes [i 3000] (let [v (swap! a bump-tree i)] nil))
    (settle! a)
    (report "ARM-E watched, defn swaps (value position):" p0)))

(println "PROBE DONE")
