;; the small-vector door as a user-level copy (C11 wave 3 lane A): the fast-path gate before core.vs carries it.
;; tup-class: an element's field class — 1 an int32-range Long, 5 any other Long, 2 a Double, 0 anything else;
;; tup-join: the narrowest class holding both (1+5 = 5; a Double with a Long, or any 0, is 0: no tuple)
(ns door4
  (:require [clojure.string :as str] [vs.memstat :as ms]))

(defn tup-class [e]
  (let [k (vs.core/rt-nkind e)]
    (if (= k 0)
      (if (< e -2147483648) 5 (if (< 2147483647 e) 5 1))
      0)))
(defn tup-join [a b]
  (if (= a b) a (if (= a 0) 0 (if (= b 0) 0 (if (= a 2) 0 (if (= b 2) 0 5))))))
(def sh1 (vs.core/prog-h-tuple-shape 4 1))
(def sh5 (vs.core/prog-h-tuple-shape 4 5))
(defn tup4 [a b c d]
  (let [k (tup-join (tup-join (tup-class a) (tup-class b)) (tup-join (tup-class c) (tup-class d)))]
    (if (= k 0)
      (vector a b c d)
      (let [t (vs.core/rt-struct-alloc-t (if (= k 1) sh1 sh5) 0 0 132)]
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

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))

(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))
(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn add-row-v [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
(defn add-row-t [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name (tup4 (min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))))
    (assoc! acc name (tup4 t t t 1))))
(defn add-row-c [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name (vector (min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))))
    (assoc! acc name (vector t t t 1))))
(defn fold-c [lines] (persistent! (reduce add-row-c (transient {}) (map parse-line lines))))
(defn fold-t2 [lines] (persistent! (reduce (fn [acc l] (let [i (str/index-of l ";") name (subs l 0 i) t (parse-tenths (subs l (inc i)))] (if-let [s (get acc name)] (assoc! acc name (tup4 (min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3)))) (assoc! acc name (tup4 t t t 1))))) (transient {}) lines)))
(defn fold-v [lines] (persistent! (reduce add-row-v (transient {}) (map parse-line lines))))
(defn fold-t [lines] (persistent! (reduce add-row-t (transient {}) (map parse-line lines))))

(defn lap [label n t0]
  (let [l (ms/lap!) ab (ms/lap-bytes l) a (nth ab 0) us (quot (- (System/nanoTime) t0) 1000)]
    (println label "B/row" (quot a n) "ns/row" (quot (* 1000 us) n) "allocs" (subvec l 0 16))))

(def x (tup4 -3 7 9 1))
(def y (tup4 -3 7 9 4294967296))
(def z (tup4 1.5 2.5 3.0 4.0))
(def w (tup4 1 2.5 3 4))
(println "door" (vs.core/rt-tuple? x) (vs.core/rt-tuple? y) (vs.core/rt-tuple? z) (vs.core/rt-tuple? w))
(println "sem" (vector? x) (= x [-3 7 9 1]) (= [-3 7 9 1] x) (= (hash x) (hash [-3 7 9 1])) (nth x 0) (get x 1) (count x)
         (= y [-3 7 9 4294967296]) (nth y 3) (= z [1.5 2.5 3.0 4.0]) (= w [1 2.5 3 4]))
(println "sem2" (pr-str x) (assoc x 0 5) (conj x 2) (seq x) (pop x) (peek x) (x 2) (reduce + x) (into [] x)
         (let [[a b] x] (+ a b)) (= {x 1} {[-3 7 9 1] 1}) (compare x [-3 7 9 2]))
(def lines (str/split-lines (slurp file)))
(def chunks (vec (partition-all 20000 lines)))
(def c0 (nth chunks 1))
(def m (count c0))
(ms/lap!)
(dotimes [k 2]
  (let [t0 (System/nanoTime) a (fold-v c0)] (lap "fold-vector" m t0))
  (let [t0 (System/nanoTime) b (fold-t c0)] (lap "fold-tuple" m t0))
  (let [t0 (System/nanoTime) b (fold-c c0)] (lap "fold-vector-call" m t0))
  (let [t0 (System/nanoTime) b (fold-t2 c0)] (lap "fold-tuple-inline" m t0)))
(def fv (fold-v c0))
(def ft (fold-t c0))
(println "same" (= fv ft) (count ft) (first (sort (map (fn [[k v]] (str k v)) ft))))
