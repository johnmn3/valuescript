;; stream 3: bench/plb2/matmul.vs as written (top-level let), with the live census and the epoch gate printed after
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
(defn live [] (let [a (js/kr.alloc_class_audit)] [(nth a 3) (nth a 4) (nth a 5) (nth a 14)]))
(println "before   live c3 c4 c5 c14" (live) "epoch" (js/kr.retire_epoch_current) "min-safe" (js/kr.retire_min_safe_epoch))
(let [n (if (seq *command-line-args*) (js/parseInt (first *command-line-args*)) 100)
      a (matgen n)
      _ (println "matgen x1 live" (live) "epoch" (js/kr.retire_epoch_current) "min-safe" (js/kr.retire_min_safe_epoch))
      b (matgen n)
      c (matmul a b n)
      mid (unsigned-bit-shift-right n 1)]
  (println "matmul   live" (live) "epoch" (js/kr.retire_epoch_current) "min-safe" (js/kr.retire_min_safe_epoch))
  (println (aget (aget c mid) mid)))
