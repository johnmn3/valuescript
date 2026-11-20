(ns k8bnth
  (:require [vs.memstat :as m]))

;; K8 (b) mechanism: the arity table sv_alam builds is `(cons 1 (cons f1 (cons 2 (cons f2 nil))))`. Is it a kernel list,
;; and does an indexed read of it cost one 128-B + one 576-B block per step from the head (afn_pick's $seqat)?
(defn lap-line [label n lap]
  (let [nz (filterv (fn [c] (or (pos? (nth lap c)) (pos? (nth lap (+ 16 c))))) (range 16))
        parts (mapv (fn [c] (str "c" c "=" (nth lap c) "/" (nth lap (+ 16 c)))) nz)]
    (println (str "ROW " label " n=" n " classes(allocs/frees)=" (apply str (interpose " " parts))))))
(defn nths [l k n] (loop [i 0 x nil] (if (< i n) (recur (inc i) (nth l k)) x)))
(let [l (cons 1 (cons (fn [a] a) (cons 2 (cons (fn [a x] (+ a x)) nil))))
      n 1000]
  (println "KIND list?" (list? l) "seq?" (seq? l) "count" (count l) (type l))
  (doseq [k [0 1 2 3]]
    (m/lap!)
    (nths l k n)
    (lap-line (str "nth-" k) n (m/lap!))))
(println "DONE")
