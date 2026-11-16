(ns cm.u16m (:require [vs.memstat :as m]))
(defn now [] (System/nanoTime))
(defn bench [what f v n]
  (f v 2000)
  (m/lap!)
  (let [t0 (now) r (f v n) t1 (now) lap (m/lap!) ab (m/lap-bytes lap)]
    (println (str "CM|" what "|" n "|" (quot (* 10 (- t1 t0)) n) "|" (quot (* 10 (nth ab 0)) n) "|" (quot (* 10 (- (nth ab 0) (nth ab 1))) n) "|" r "|"))))
(defmacro u16m [s i] `(+ (.charCodeAt ~s ~i) (* 256 (.charCodeAt ~s (+ ~i 1)))))
(defn R-macro [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16m s (* 2 (bit-and i 1023)))))) a)))
(let [n 200000 s (apply str (repeat 8000 "abcdefgh"))]
  (bench "u16 through a defmacro (session compile)" R-macro s n))
