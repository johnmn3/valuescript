(ns release)
;; stream 3: what an overwriting aset leaves live, by size class (js/kr.alloc_class_audit), CP17 against the probe pair
(defn audit [] (js/kr.alloc_class_audit))
(defn ldiff [x y] (mapv (fn [c] (- (nth y c) (nth x c))) (range 15)))
(defn growth [churn!] (churn!) (churn!) (let [x (audit) y (audit) cost (ldiff x y) a0 (audit)] (churn!) (mapv - (ldiff a0 (audit)) cost)))
(def drow (double-array 100))
(def irow (int-array 100))
(def orow (make-array 100))
(println "aset double x20000      " (growth (fn [] (dotimes [i 20000] (aset drow (mod i 100) (* 1.5 i))))))
(println "aset big int x20000     " (growth (fn [] (dotimes [i 20000] (aset irow (mod i 100) (+ i 1000000000))))))
(println "aset string x20000      " (growth (fn [] (dotimes [i 20000] (aset orow (mod i 100) (str "s" i))))))
(println "matmul j-loop shape     " (growth (fn [] (dotimes [k 100] (let [t (aget drow k)] (dotimes [j 100] (aset drow j (+ (aget drow j) (* t 0.5)))))))))
(defn mm [n]
  (let [a (make-array n) c (make-array n)]
    (dotimes [i n] (aset a i (double-array n)) (aset c i (double-array n)))
    (dotimes [i n] (dotimes [k n] (let [t (aget (aget a i) k) ci (aget c i) bk (aget a k)] (dotimes [j n] (aset ci j (+ (aget ci j) (* t (aget bk j))))))))
    c))
(println "matmul n=60             " (growth (fn [] (mm 60))))
