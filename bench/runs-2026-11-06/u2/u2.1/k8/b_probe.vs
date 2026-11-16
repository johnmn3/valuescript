(ns k8bprobe
  (:require [vs.memstat :as m]))

;; K8 (b) discriminator: a LOCAL multi-arity fn value, called n times through a fn value, lapped by size class. The
;; arity the call picks sits FIRST, SECOND or THIRD in the fn's (count fn …) list; and a defn as a value for control.
;; Block sizes by class: [4 8 16 32 64 128 288 576 832 1088 1600 2112 3200 4224 10240 0].
(defn lap-line [label n t lap]
  (let [nz (filterv (fn [c] (or (pos? (nth lap c)) (pos? (nth lap (+ 16 c))))) (range 16))
        parts (mapv (fn [c] (str "c" c "=" (nth lap c) "/" (nth lap (+ 16 c)))) nz)]
    (println (str "ROW " label " n=" n " ns_per_call=" (long (/ (* t 1000000.0) n))
                  " classes(allocs/frees)=" (apply str (interpose " " parts))))))
(defn shape [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime) r (f n) t (/ (- (System/nanoTime) t0) 1000000.0) lap (m/lap!)]
    (lap-line label n t lap) r))
(defn call2 [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f 1 2)) acc)))
(defn call1 [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f 1)) acc)))
(defn multi ([x] x) ([x y] (+ x y)))
(defn mk-second [] (fn ([a] a) ([a x] (+ a x))))
(defn mk-first [] (fn ([a x] (+ a x)) ([a] a)))
(defn mk-third [] (fn ([] 0) ([a] a) ([a x] (+ a x))))
(defn mk-rest [] (fn ([a] a) ([a x & r] (+ a x))))

(m/lap!)
(let [s (mk-second) f (mk-first) t (mk-third) r (mk-rest) n 1000]
  (shape "defn-multi/2" n (fn [n] (call2 multi n)))
  (shape "local-arity2-second/2" n (fn [n] (call2 s n)))
  (shape "local-arity2-first/2" n (fn [n] (call2 f n)))
  (shape "local-arity3-third/2" n (fn [n] (call2 t n)))
  (shape "local-second/1" n (fn [n] (call1 s n)))
  (shape "local-rest/2" n (fn [n] (call2 r n)))
  (println "TYPE" (type s) (fn? s) (ifn? s)))
(m/lap!)
(shape "build-local" 1000 (fn [n] (loop [i 0 x nil] (if (< i n) (recur (inc i) (mk-second)) x))))
(println "DONE")
