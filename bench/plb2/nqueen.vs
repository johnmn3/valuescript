;; plb2 nqueen — N-Queens with bitwise backtracking
;; Same algorithm as plb2/src/javascript/nqueen.js

(defn nq-solve [n]
  (let [a (make-array n)
        l (make-array n)
        c (make-array n)
        r (make-array n)
        y0 (dec (bit-shift-left 1 n))]
    (dotimes [k n]
      (aset a k -1)
      (aset l k 0)
      (aset c k 0)
      (aset r k 0))
    (loop [k 0
           m 0]
      (if (< k 0)
        m
        (let [y (bit-and (bit-or (bit-or (aget l k) (aget c k)) (aget r k)) y0)]
          (if (not (zero? (unsigned-bit-shift-right (bit-xor y y0) (inc (aget a k)))))
            ;; find next valid column
            (let [i (loop [i (inc (aget a k))]
                      (if (>= i n)
                        i
                        (if (zero? (bit-and y (bit-shift-left 1 i)))
                          i
                          (recur (inc i)))))]
              (if (< k (dec n))
                ;; place queen and go deeper
                (let [z (bit-shift-left 1 i)
                      k1 (inc k)]
                  (aset a k i)
                  (aset l k1 (bit-shift-left (bit-or (aget l k) z) 1))
                  (aset c k1 (bit-or (aget c k) z))
                  (aset r k1 (unsigned-bit-shift-right (bit-or (aget r k) z) 1))
                  (recur k1 m))
                ;; found a solution, backtrack
                (recur (dec k) (inc m))))
            ;; no more valid columns, backtrack
            (do
              (aset a k -1)
              (recur (dec k) m))))))))

(let [n (if (seq *command-line-args*)
          (js/parseInt (first *command-line-args*))
          15)]
  (println (nq-solve n)))
