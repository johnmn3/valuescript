;; stream 3: matmul.vs's shape with a census INSIDE matmul (every 30 rows of i): does live grow during the loop, and is the
;; epoch held (min-safe below current: a pinned reader) while it runs? (mm3.vs reads only before and after matmul)
(defn live [] (let [a (js/kr.alloc_class_audit)] [(nth a 3) (nth a 4) (nth a 5) (nth a 14)]))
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
      (when (zero? (mod i 30))
        (println "i" i "live c3 c4 c5 c14" (live) "epoch" (js/kr.retire_epoch_current) "min-safe" (js/kr.retire_min_safe_epoch)))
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
  (println (aget (aget c mid) mid))
  (println "after live" (live) "epoch" (js/kr.retire_epoch_current) "min-safe" (js/kr.retire_min_safe_epoch)))
