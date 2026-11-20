(ns fnvallap
  (:require [vs.memstat :as m]))

;; K8 (U2.0 product 4): the fn-value call, attributed by size class with a vs.memstat lap around n calls.
;; Block sizes by class: [4 8 16 32 64 128 288 576 832 1088 1600 2112 3200 4224 10240 0] (m/block-sizes).
;; Two call shapes per fn value, both through a PARAMETER fn value `f` (the same call-site lowering as a let-bound local):
;;   small: (f (bit-and i 63) 1)  — both args and the result stay in the small-int table (< 4096, permanent boxes):
;;          every allocation the lap shows is the CALL PATH's own, not a box of a value.
;;   big:   (f acc (inc i))       — xf_bench2's loop shape: args and result are past the table / past i32.
;; Run 1 (fnval_lap.run1.vs / .run1.out) was the first draft; this file adds the small shape, the multi-arity DEFN, the loop
;; baselines and the apply shapes.

(defn add2 [a x] (+ a x))
(defn multi ([] 0) ([x] x) ([x y] (+ x y)))

(defn lap-line [label n t lap]
  (let [nz (filterv (fn [c] (or (pos? (nth lap c)) (pos? (nth lap (+ 16 c))))) (range 16))
        parts (mapv (fn [c] (str "c" c "[" (nth (m/block-sizes) c) "B]=" (nth lap c) "/" (nth lap (+ 16 c)))) nz)
        ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " ns_per_call=" (long (/ (* t 1000000.0) n))
                  " allocB_per_call=" (/ (long (* 100 (/ (nth ab 0) n))) 100.0)
                  " classes(allocs/frees)=" (apply str (interpose " " parts))))
    (println (str "VEC " label " n=" n " " lap))))

(defn shape [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (f n)
        t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!)]
    (lap-line label n t lap)
    r))

;; loop baselines (no call)
(defn b-small [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ (bit-and i 63) 1)) acc)))
(defn b-big [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (inc i))) acc)))
;; a defn called by name (no fn value)
(defn d-small [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (add2 (bit-and i 63) 1)) acc)))
(defn d-big [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (add2 acc (inc i))) acc)))
;; through a parameter fn value
(defn call-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f (bit-and i 63) 1)) acc)))
(defn call-big [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc (inc i))) acc)))
;; xf_bench2's loop-fnval, even i only
(defn call-even [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (even? i) (f acc (inc i)) acc)) acc)))
;; through (apply f [a b])
(defn apply-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (apply f [(bit-and i 63) 1])) acc)))
(defn apply-big [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (apply f [acc (inc i)])) acc)))

(defn run-size [n]
  (println (str "SIZE " n))
  (shape "base-small" n b-small)
  (shape "base-big" n b-big)
  (shape "defn-direct-small" n d-small)
  (shape "defn-direct-big" n d-big)
  (let [k 0
        fs [["plus-as-value" +] ["local-fn" (fn [a x] (+ a x))] ["capturing-fn" (fn [a x] (+ a x k))]
            ["defn-as-value" add2] ["multi-arity-defn-as-value" multi] ["local-multi-arity-fn" (fn ([a] a) ([a x] (+ a x)))]]]
    (doseq [[nm f] fs]
      (shape (str nm "/small") n (fn [n] (call-small f n)))
      (shape (str nm "/big") n (fn [n] (call-big f n))))
    (shape "loop-fnval(+,even-only,n/2 calls)" n (fn [n] (call-even + n)))
    (shape "apply-local-fn/small" n (fn [n] (apply-small (fn [a x] (+ a x)) n)))
    (shape "apply-local-fn/big" n (fn [n] (apply-big (fn [a x] (+ a x)) n)))))

(m/lap!)
(run-size 1000)
(run-size 1000)
(run-size 1000000)
(println "DONE")
