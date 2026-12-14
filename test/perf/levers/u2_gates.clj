;; unit 2 step 0 hand gates: ns an op. VS: bin/vs run u2_gates.clj 100000 · JVM: clojure -M u2_gates.clj 1000000
(ns u2-gates)
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(deftype T2 [k] P (pm [_ x] (- x k)))
(defrecord R [a b])
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [_x] 1)
(defmethod mm :b [_x] 2)

;; the eight rows, verbatim from test/perf/scoreboard/prim_rows.clj
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn double-add [n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x 1.5)) x)))
(defn closure-call [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc))))
(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))
(defn kw-lookup [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn record-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))

;; the hand gates: each row with the one fact unit 2 would supply written by hand
;; -L: the unclassed read declared long, (long ...), which is what a typed carry door / typed entry gives the loop
(defn vec-nth-L [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nth v (rem i 1000))))) acc)))
(defn protocol-mono-L [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (pm t i)))) acc))))
;; -D: protocol-mono with the receiver's type proven: the inline impl's body called directly (P4b §6 (a))
(defn t1-pm [k x] (+ x k))
(defn protocol-mono-D [n] (let [t (T1. 3) k (.-k t)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (t1-pm k i))) acc))))
(defn closure-call-L [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (g i)))) acc))))
(defn multimethod-call-L [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (mm (if (even? i) a b))))) acc))))
(defn kw-lookup-L [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (:b m)))) acc)))
(defn record-field-L [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (:a r)))) acc)))
(defn map-get-int-L [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (get m (rem i 1000))))) acc)))

(defn rows [n]
      (let [v (vec (range 1000))
            m (zipmap (range 1000) (range 1000))
            m3 (zipmap [:a :b :c] (map inc (range 3)))
            rr (R. (+ 5 (rem n 7)) 2)]
           [["vec-nth" #(vec-nth n v)] ["vec-nth-L" #(vec-nth-L n v)]
            ["protocol-mono" #(protocol-mono n)] ["protocol-mono-L" #(protocol-mono-L n)] ["protocol-mono-D" #(protocol-mono-D n)]
            ["double-add" #(double-add n)]
            ["closure-call" #(closure-call n 7)] ["closure-call-L" #(closure-call-L n 7)]
            ["multimethod-call" #(multimethod-call n)] ["multimethod-call-L" #(multimethod-call-L n)]
            ["kw-lookup" #(kw-lookup n m3)] ["kw-lookup-L" #(kw-lookup-L n m3)]
            ["record-field" #(record-field n rr)] ["record-field-L" #(record-field-L n rr)]
            ["map-get-int" #(map-get-int n m)] ["map-get-int-L" #(map-get-int-L n m)]]))

(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
      (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
      (let [ts (loop [i 0 acc []]
                     (if (< i 5)
                         (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
                         acc))
            r (g)]
           (println "GATE" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))
(defn -main [& args]
      (let [n (parse-long (first args))]
           (doseq [[nm g] (rows n)] (row nm n g))))

(when (seq *command-line-args*) (apply -main *command-line-args*))
