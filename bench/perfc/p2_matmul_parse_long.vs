;; wave-8 P2 re-derivation probe: bench/plb2/matmul.vs with its size taken by parse-long instead of js/parseInt (PLAN M6), nothing else changed
;; plb2 matmul — 1500x1500 matrix multiplication
;; Same algorithm as plb2/src/javascript/matmul.js

(defn matgen [n]
  (let [a (make-array n)
        tmp (/ 1.0 n n)]
    (dotimes [i n]
      (let [row (double-array n)]
        (dotimes [j n]
          (aset row j (* tmp (- i j) (+ i j))))
        (aset a i row)))
    a))

(defn matmul [a b n]
  (let [c (make-array n)]
    (dotimes [i n]
      (aset c i (double-array n)))
    (dotimes [i n]
      (dotimes [k n]
        (let [t (aget (aget a i) k)
              ci (aget c i)
              bk (aget b k)]
          (dotimes [j n]
            (aset ci j (+ (aget ci j) (* t (aget bk j))))))))
    c))

(let [n (if (seq *command-line-args*)
          (parse-long (first *command-line-args*))
          1500)
      a (matgen n)
      b (matgen n)
      c (matmul a b n)
      mid (unsigned-bit-shift-right n 1)]
  (println (aget (aget c mid) mid)))
