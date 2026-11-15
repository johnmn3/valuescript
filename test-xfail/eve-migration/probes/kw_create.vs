(ns kw-create
  "EM4 §1 (EVM-18, PERFORMANCE.md §4.4): the VS slab a new interned keyword keeps, before any change. One reading a
   process (a compiled program frees only what an atom's write replaces, so a row's garbage must not reach the next):
   *command-line-args* <kind> <n> — kind `kw` (n distinct new keywords :k<i>), `str` (the same n names as strings:
   a keyword's name without the interning), `again` (n keywords made, then the same n names made again: the second
   pass is an already-interned name). Each value is held in a vector built through a transient, so what a key keeps is
   what stays; the vector's own share is the `int` row (n boxed-free longs held the same way).
   Prints `KW <kind> <n> alloc/key <B> kept/key <B>` from vs.memstat's laps (the kernel's per-class tracking)."
  (:require [vs.memstat :as m]))

(def args *command-line-args*)
(def kind (or (first args) "kw"))
(def n (parse-long (or (second args) "1000")))
(def names (mapv (fn [i] (str "k" i)) (range n)))
(def sink (atom nil))
(defn build [f] (persistent! (reduce (fn [v i] (conj! v (f i))) (transient []) (range n))))
(when (= kind "again") (reset! sink (build (fn [i] (keyword (nth names i))))))
(m/lap!)
(let [v (case kind
          "kw" (build (fn [i] (keyword (nth names i))))
          "again" (build (fn [i] (keyword (nth names i))))
          "str" (build (fn [i] (str (nth names i) "")))
          "int" (build (fn [i] i)))
      lap (m/lap!)
      [a fr] (m/lap-bytes lap)]
  (reset! sink v)
  (println "KW" kind n "alloc/key" (quot a n) "kept/key" (quot (- a fr) n)))
