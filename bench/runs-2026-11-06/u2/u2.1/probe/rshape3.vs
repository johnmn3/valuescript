(ns rshape3 (:require [vs.memstat :as m]))
(defn fmt [lap] (apply str (interpose " " (keep (fn [c] (let [a (nth lap c)] (when (pos? a) (str "c" c "=" a)))) (range 16)))))
(defn probe [label n thunk]
  (let [_ (m/lap!) v (thunk) l (m/lap!)]
    (println (str "ROW " label " n=" n " v=" v " allocB=" (first (m/lap-bytes l)) " perN=" (quot (first (m/lap-bytes l)) (max 1 n)) " " (fmt l)))))
(def stop (atom nil))
;; s0: today's shape (the landed pair's 126 B in core)
(defn s0 [f init a s n]
  (let [up (< 0 s) e (+ a (* n s))]
    (loop [x a acc init]
      (if (if up (< x e) (> x e))
        (let [r (f acc x)] (if (identical? r stop) acc (recur (+ x s) r)))
        acc))))
;; s4: s3 without the coercions: a count k from a literal bounds the loop, x steps beside it
(defn s4 [f init a s n]
  (loop [k 0 x a acc init]
    (if (< k n)
      (let [r (f acc x)] (if (identical? r stop) acc (recur (inc k) (+ x s) r)))
      acc)))
(def g (fn [acc x] acc))
(def N 100000)
(probe "s0" N (fn [] (s0 g 0 0 1 N)))
(probe "s4" N (fn [] (s4 g 0 0 1 N)))
(probe "seq-walk" N (fn [] (reduce g 0 (seq (range N)))))
;; s6: s3's shape with core.vs's own spelling of the long door, vs.core/num-long
(defn s6 [f init a s n]
  (let [a (vs.core/num-long a) s (vs.core/num-long s) n (vs.core/num-long n)]
    (loop [k 0 x a acc init]
      (if (< k n)
        (let [r (f acc x)] (if (identical? r stop) acc (recur (inc k) (+ x s) r)))
        acc))))
(probe "s6-num-long" N (fn [] (s6 g 0 0 1 N)))
(probe "s6-sum" N (fn [] (s6 + 0 0 1 N)))
