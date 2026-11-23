;; the small-vector door as a user-level copy (C11 wave 3 lane A): the fast-path gate before core.vs carries it.
;; tup-class: an element's field class — 1 an int32-range Long, 5 any other Long, 2 a Double, 0 anything else;
;; tup-join: the narrowest class holding both (1+5 = 5; a Double with a Long, or any 0, is 0: no tuple)
(ns door2
  (:require [clojure.string :as str] [vs.memstat :as ms]))

(defn tup-class [e]
  (let [k (vs.core/rt-nkind e)]
    (if (= k 0)
      (if (< e -2147483648) 5 (if (< 2147483647 e) 5 1))
      0)))
(defn tup-join [a b]
  (if (= a b) a (if (= a 0) 0 (if (= b 0) 0 (if (= a 2) 0 (if (= b 2) 0 5))))))
(defn tup4 [a b c d]
  (let [k (tup-join (tup-join (tup-class a) (tup-class b)) (tup-join (tup-class c) (tup-class d)))]
    (if (= k 0)
      (vector a b c d)
      (let [t (vs.core/rt-struct-alloc-t (vs.core/prog-h-tuple-shape 4 k) 0 0 132)]
        (vs.core/rt-struct-set-mut t 0 a)
        (vs.core/rt-struct-set-mut t 1 b)
        (vs.core/rt-struct-set-mut t 2 c)
        (vs.core/rt-struct-set-mut t 3 d)
        t))))

;; the interop hooks as the change will carry them: a tuple is no deftype instance (nil: the kernel's vector paths answer)
(vs.core/rt-var-set! " vs-jequiv"
  (fn [a b] (if (or (vs.core/rt-tuple? a) (vs.core/rt-tuple? b)) nil
              (let [r (vs.interop/-jequals a b)] (if (nil? r) (vs.interop/-jequals b a) r)))))
(def -old-jhash (vs.core/rt-var-find " vs-jhash"))
(vs.core/rt-var-set! " vs-jhash" (fn [x] (if (vs.core/rt-tuple? x) nil (-old-jhash x))))
(vs.core/rt-var-set! " vs-jinvoke1" (fn [f a] (if (vs.core/rt-tuple? f) (nth f a) (vs.interop/-jinvoke f [a]))))
(vs.core/rt-var-set! " vs-jinvoke2" (fn [f a b] (if (vs.core/rt-tuple? f) (nth f a b) (vs.interop/-jinvoke f [a b]))))


(defn lap [label n t0]
  (let [l (ms/lap!) ab (ms/lap-bytes l) a (nth ab 0) us (quot (- (System/nanoTime) t0) 1000)]
    (println label "B/row" (quot a n) "ns/row" (quot (* 1000 us) n) "allocs" (subvec l 0 16))))
(def c0 (vec (range 20000)))
(def m 20000)
(def tt (tup4 -3 7 9 1))
(def vv [(+ -3 0) 7 9 1])
(defn cls [e] (vs.core/rt-nkind e))
(ms/lap!)
(dotimes [r 2]
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (+ a 1)) 0 c0)] (lap "empty" m t0))
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (if (tup4 l 7 9 1) (+ a 1) a)) 0 c0)] (lap "tup4-build-pos" m t0))
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (if (tup4 (- l) 7 9 1) (+ a 1) a)) 0 c0)] (lap "tup4-build-neg" m t0))
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (if (vs.core/rt-struct-alloc-t (vs.core/prog-h-tuple-shape 4 1) 0 0 132) (+ a 1) a)) 0 c0)] (lap "alloc+shape" m t0))
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (+ a (cls l) (cls 7) (cls 9) (cls 1))) 0 c0)] (lap "nkind4" m t0))
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (if (< l -2147483648) a (if (< 2147483647 l) a (+ a 1)))) 0 c0)] (lap "range-cmp" m t0))
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (+ a (nth tt 0) (nth tt 1) (nth tt 2) (nth tt 3))) 0 c0)] (lap "nth4-tuple" m t0))
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (+ a (nth vv 0) (nth vv 1) (nth vv 2) (nth vv 3))) 0 c0)] (lap "nth4-vector" m t0))
  (let [t0 (System/nanoTime) x (persistent! (reduce (fn [a l] (assoc! a "k" tt)) (transient {}) c0))] (lap "assoc!-tuple" m t0))
  (let [t0 (System/nanoTime) x (persistent! (reduce (fn [a l] (assoc! a "k" vv)) (transient {}) c0))] (lap "assoc!-vector" m t0))
  (let [t0 (System/nanoTime) x (reduce (fn [a l] (if (get {"k" tt} "k") (+ a 1) a)) 0 c0)] (lap "get-tuple-val" m t0)))
