;; stream 3: bench/plb2/matmul.vs with n a literal (no *command-line-args* read before matmul): does the args read mark the
;; top-level let's depth? (peak RSS against the bench at 300)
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

(let [n 300
      a (matgen n)
      b (matgen n)
      c (matmul a b n)
      mid (unsigned-bit-shift-right n 1)]
  (println (aget (aget c mid) mid)))
