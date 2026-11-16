(ns cm.reads (:require [vs.memstat :as m]))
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
(deftype Rec [^:int32 id ^:float64 score ^:boolean active])
(deftype RecU [id name score active])
(defn build-longs [k] (loop [i 0 v (transient [])] (if (< i k) (recur (inc i) (conj! v i)) (persistent! v))))
(defn build-dbls [k] (loop [i 0 v (transient [])] (if (< i k) (recur (inc i) (conj! v (* 1.5 i))) (persistent! v))))

;; ---- vector nth ----
(defn L-nth-nil   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (nth v (bit-and i 1023))) s (inc s))) s)))
(defn L-nth-sum   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (nth v (bit-and i 1023)))) s)))
(defn L-nthd-nil  [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (nth v (bit-and i 1023))) s (inc s))) s)))
(defn L-nthd-sum  [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (nth v (bit-and i 1023)))) s)))
(defn L-vcall-nil [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (v (bit-and i 1023))) s (inc s))) s)))
(defn L-vget-nil  [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (get v (bit-and i 1023))) s (inc s))) s)))
;; ---- map ----
(defn L-get-nil   [m n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (get m :score)) s (inc s))) s)))
(defn L-kw-nil    [m n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (:score m)) s (inc s))) s)))
(defn L-mcall-nil [m n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (m :score)) s (inc s))) s)))
(defn L-kw-sum    [m n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (:score m))) s)))
(defn L-kwid-nil  [m n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (:id m)) s (inc s))) s)))
(defn L-kwid-sum  [m n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (:id m))) s)))
;; ---- struct fields ----
(defn L-f64-nil   [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (.-score r)) s (inc s))) s)))
(defn L-f64-sum   [r n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (.-score r))) s)))
(defn L-i32-nil   [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (.-id r)) s (inc s))) s)))
(defn L-i32-sum   [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (.-id r))) s)))
(defn L-bool-if   [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (.-active r) (inc s) s)) s)))
(defn L-ufld-nil  [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (.-score r)) s (inc s))) s)))
(defn L-ufld-sum  [r n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (.-score r))) s)))
;; ---- struct in a vector (phase 1's row) ----
(defn L-vrec-sum  [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (.-score (nth v (bit-and i 1023))))) s)))
(defn L-vmap-sum  [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (:score (nth v (bit-and i 1023))))) s)))

(let [n 200000
      vl (build-longs 1024)
      vd (build-dbls 1024)
      m {:id 7 :name "station" :score 2.5 :active true}
      r (Rec. 7 2.5 true)
      ru (RecU. 7 "station" 2.5 true)
      vr (loop [i 0 v (transient [])] (if (< i 1024) (recur (inc i) (conj! v (Rec. i (* 1.5 i) true))) (persistent! v)))
      vm (loop [i 0 v (transient [])] (if (< i 1024) (recur (inc i) (conj! v {:id i :name "station" :score (* 1.5 i) :active true})) (persistent! v)))]
  (bench "nth of a vector of longs, nil-tested" L-nth-nil vl n)
  (bench "nth of a vector of longs + boxed sum" L-nth-sum vl n)
  (bench "nth of a vector of doubles, nil-tested" L-nthd-nil vd n)
  (bench "nth of a vector of doubles + double sum" L-nthd-sum vd n)
  (bench "(v i) vector as a fn, nil-tested" L-vcall-nil vl n)
  (bench "(get v i) of a vector, nil-tested" L-vget-nil vl n)
  (bench "(get m :score) 4-key map, nil-tested" L-get-nil m n)
  (bench "(:score m) 4-key map, nil-tested" L-kw-nil m n)
  (bench "(m :score) 4-key map, nil-tested" L-mcall-nil m n)
  (bench "(:score m) 4-key map + double sum" L-kw-sum m n)
  (bench "(:id m) 4-key map (small int), nil-tested" L-kwid-nil m n)
  (bench "(:id m) 4-key map + boxed sum" L-kwid-sum m n)
  (bench "struct float64 field, nil-tested" L-f64-nil r n)
  (bench "struct float64 field + double sum" L-f64-sum r n)
  (bench "struct int32 field, nil-tested" L-i32-nil r n)
  (bench "struct int32 field + sum" L-i32-sum r n)
  (bench "struct boolean field as an if test" L-bool-if r n)
  (bench "unhinted deftype field, nil-tested" L-ufld-nil ru n)
  (bench "unhinted deftype field + double sum" L-ufld-sum ru n)
  (bench "(.-score (nth v i)) struct in a vector + double sum" L-vrec-sum vr n)
  (bench "(:score (nth v i)) map in a vector + double sum" L-vmap-sum vm n))
