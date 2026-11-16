(ns cm.calls (:require [vs.memstat :as m]))
(defn now [] (System/nanoTime))
(defn cls-str [lap]
  (loop [c 0 acc ""]
    (if (< c 15)
      (recur (inc c) (if (pos? (nth lap c)) (str acc " c" c ":" (nth lap c) "/" (nth lap (+ 16 c))) acc))
      (if (pos? (nth lap 32)) (str acc " c15:+" (nth lap 32) "B") acc))))
(defn report [what n dt lap r]
  (let [ab (m/lap-bytes lap) a (nth ab 0) fr (nth ab 1)]
    (println (str "CM|" what "|" n "|" (quot (* 10 dt) n) "|" (quot (* 10 a) n) "|" (quot (* 10 (- a fr)) n) "|" r "|" (cls-str lap)))))
(defn bench [what f v n]
  (f v 2000)
  (m/lap!)
  (let [t0 (now) r (f v n) t1 (now) lap (m/lap!)]
    (report what n (- t1 t0) lap r)))
;; ---- callees ----
(defn c0i [] 7)                          ;; a template: THE INLINER copies it
(defn id1i [x] x)                        ;; a template
(defn c0 ([] 7) ([x] x))                 ;; multi-arity: no template, a real call; body a literal (no scope in the callee)
(defn z0 ([] 0) ([x] x))                 ;; the same, answering 0
(defn id1 ([x] x) ([x y] x))             ;; identity, a real call
(defn d1 ([x] 1.5) ([x y] x))            ;; a double literal
(defn dmul ([x] (* 1.5 x)) ([x y] x))    ;; a double computed
(defn c0s [] (if (nil? 7) (c0s) 7))      ;; names itself: no template; its body holds a call, so the callee opens a scope
(defn add1 ([x] (+ x 1)) ([x y] x))      ;; one boxed add in the callee, small result
(defn big1 ([x] (+ x 100000)) ([x y] x)) ;; one boxed add in the callee, result past 4,096
(defn mk-adder [k] (fn [x] (+ x k)))
(defn mk-id [] (fn [x] x))
(defprotocol Shape (area [this]) (scaled [this k]))
(deftype Sq [^:int32 side] Shape (area [_] side) (scaled [_ k] (+ side k)))
(deftype SqM [side] Shape (area [_] side) (scaled [_ k] (+ side k)))

;; ---- loops: [v n] -> value ----
(defn L-int      [v n] (loop [i 0 s 0]   (if (< i n) (recur (inc i) (+ s 3)) s)))
(defn L-dbl      [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s 1.5)) s)))
(defn L-c0i-sum  [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (c0i))) s)))
(defn L-id1i-sum [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (id1i i))) s)))
(defn L-c0-nil   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (c0)) s (inc s))) s)))
(defn L-z0-sum   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (z0))) s)))
(defn L-c0-sum   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (c0))) s)))
(defn L-c0s-nil  [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (c0s)) s (inc s))) s)))
(defn L-id1s-nil [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (id1 (bit-and i 1023))) s (inc s))) s)))
(defn L-id1b-nil [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (id1 (+ i 100000))) s (inc s))) s)))
(defn L-id1s-sum [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (id1 (bit-and i 1023)))) s)))
(defn L-add1-nil [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (add1 (bit-and i 1023))) s (inc s))) s)))
(defn L-big1-nil [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (big1 (bit-and i 1023))) s (inc s))) s)))
(defn L-d1-nil   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (d1 (bit-and i 1023))) s (inc s))) s)))
(defn L-d1-sum   [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (d1 (bit-and i 1023)))) s)))
(defn L-dmul-nil [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (dmul (bit-and i 1023))) s (inc s))) s)))
(defn L-dmul-sum [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (dmul (bit-and i 1023)))) s)))
(defn L-clo-nil  [f n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (f (bit-and i 1023))) s (inc s))) s)))
(defn L-p0-nil   [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (area r)) s (inc s))) s)))
(defn L-p1-nil   [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (scaled r 3)) s (inc s))) s)))
(defn L-p0-sum   [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (area r))) s)))
(defn L-m0-nil   [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (.area r)) s (inc s))) s)))

(let [n 200000]
  (bench "loop: int add (rung)" L-int nil n)
  (bench "loop: double add (rung)" L-dbl nil n)
  (bench "call0 template (inlined) + sum" L-c0i-sum nil n)
  (bench "call1 identity template (inlined) + sum" L-id1i-sum nil n)
  (bench "call0 real, pure callee, result nil-tested" L-c0-nil nil n)
  (bench "call0 real answering 0 + boxed sum (no fresh box)" L-z0-sum nil n)
  (bench "call0 real answering 7 + boxed sum (sum past 4096)" L-c0-sum nil n)
  (bench "call0 real, callee opens a scope, nil-tested" L-c0s-nil nil n)
  (bench "call1 identity, small int arg, nil-tested" L-id1s-nil nil n)
  (bench "call1 identity, int arg past 4096, nil-tested" L-id1b-nil nil n)
  (bench "call1 identity, small arg + boxed sum" L-id1s-sum nil n)
  (bench "call1 (+ x 1) small, nil-tested" L-add1-nil nil n)
  (bench "call1 (+ x 100000), nil-tested" L-big1-nil nil n)
  (bench "call1 answering the double 1.5, nil-tested" L-d1-nil nil n)
  (bench "call1 answering the double 1.5 + double sum" L-d1-sum nil n)
  (bench "call1 (* 1.5 x), nil-tested" L-dmul-nil nil n)
  (bench "call1 (* 1.5 x) + double sum" L-dmul-sum nil n)
  (bench "closure (fn [x] x) through a param, nil-tested" L-clo-nil (mk-id) n)
  (bench "closure (fn [x] (+ x k)) through a param, nil-tested" L-clo-nil (mk-adder 3) n)
  (bench "protocol method/0 on a fixed-layout deftype, nil-tested" L-p0-nil (Sq. 5) n)
  (bench "protocol method/1 on a fixed-layout deftype, nil-tested" L-p1-nil (Sq. 5) n)
  (bench "protocol method/0 on a fixed-layout deftype + sum" L-p0-sum (Sq. 5) n)
  (bench "protocol method/0 on a map deftype, nil-tested" L-p0-nil (SqM. 5) n)
  (bench "(.area r) method call on a fixed-layout deftype, nil-tested" L-m0-nil (Sq. 5) n)
  (bench "loop: int add (rung) again" L-int nil n))
