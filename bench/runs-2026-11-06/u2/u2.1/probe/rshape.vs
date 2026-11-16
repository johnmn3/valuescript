(ns rshape (:require [vs.memstat :as m]))
(defn fmt [lap] (apply str (interpose " " (keep (fn [c] (let [a (nth lap c)] (when (pos? a) (str "c" c "=" a)))) (range 16)))))
(defn probe [label n thunk]
  (let [_ (m/lap!) v (thunk) l (m/lap!)]
    (println (str "ROW " label " n=" n " v=" v " allocB=" (first (m/lap-bytes l)) " perN=" (quot (first (m/lap-bytes l)) (max 1 n)) " " (fmt l)))))
(def stop (atom nil))
;; S0: today's shape (x stepped by s, compared against e = a + n*s, direction up)
(defn s0 [f init a s n]
  (let [up (< 0 s) e (+ a (* n s))]
    (loop [x a acc init]
      (if (if up (< x e) (> x e))
        (let [r (f acc x)] (if (identical? r stop) acc (recur (+ x s) r)))
        acc))))
;; S1: hi/lo element counter, x computed per element
(defn s1 [f init a s n]
  (loop [hi 0 lo 0 acc init]
    (if (< (+ (* 4096 hi) lo) n)
      (let [r (f acc (+ a (* s (+ (* 4096 hi) lo))))]
        (if (identical? r stop) acc (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0) r)))
      acc)))
;; S2: long coercions, a plain counter k
(defn s2 [f init a s n]
  (let [a (long a) s (long s) n (long n)]
    (loop [k 0 acc init]
      (if (< k n)
        (let [r (f acc (+ a (* k s)))] (if (identical? r stop) acc (recur (inc k) r)))
        acc))))
;; S3: x stepped, the bound compared through a counter
(defn s3 [f init a s n]
  (let [a (long a) s (long s) n (long n)]
    (loop [k 0 x a acc init]
      (if (< k n)
        (let [r (f acc x)] (if (identical? r stop) acc (recur (inc k) (+ x s) r)))
        acc))))
(def g (fn [acc x] acc))
(def N 100000)
(probe "s0" N (fn [] (s0 g 0 0 1 N)))
(probe "s1" N (fn [] (s1 g 0 0 1 N)))
(probe "s2" N (fn [] (s2 g 0 0 1 N)))
(probe "s3" N (fn [] (s3 g 0 0 1 N)))
(probe "s0-sum" N (fn [] (s0 + 0 0 1 N)))
(probe "s3-sum" N (fn [] (s3 + 0 0 1 N)))
(probe "seq-walk" N (fn [] (reduce g 0 (seq (range N)))))
