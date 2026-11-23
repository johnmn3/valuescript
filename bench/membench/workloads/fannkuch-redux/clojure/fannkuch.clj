;; fannkuch-redux — Track 1 (optional row). Variant:
;; rules-faithful. The Benchmarks Game task per the C
;; reference's spec: rotation-counter permutation order,
;; prefix flips until the first element is 1, alternating
;; checksum, maximum flips. int-arrays for perm/work/count.
;;
;; Run: clojure -M fannkuch.clj [n]

(ns fannkuch)

(defn run [n]
      (let [perm (int-array (range n))
            work (int-array n)
            count-arr (int-array n)]
           (loop [checksum 0 maxflips 0 sign 1]
                 (let [first (aget perm 0)
                       [checksum maxflips]
                       (if (zero? first)
                           [checksum maxflips]
                           (do (System/arraycopy perm 0 work 0 n)
                               (loop [flips 0 f first]
                                     (if (zero? f)
                                         [(+ checksum (* sign flips)) (max maxflips flips)]
                                         (do (loop [lo 0 hi f]
                                                   (when (< lo hi)
                                                         (let [t (aget work lo)]
                                                              (aset work lo (aget work hi))
                                                              (aset work hi t)
                                                              (recur (inc lo) (dec hi)))))
                                             (recur (inc flips) (aget work 0)))))))
            ;; next permutation by the rotation counters
                       done (loop [i 1]
                                  (let [head (aget perm 0)]
                                       (loop [k 0]
                                             (when (< k i)
                                                   (aset perm k (aget perm (inc k)))
                                                   (recur (inc k))))
                                       (aset perm i head)
                                       (aset count-arr i (inc (aget count-arr i)))
                                       (cond
                                        (<= (aget count-arr i) i) false
                                        :else (do (aset count-arr i 0)
                                                  (if (>= (inc i) n)
                                                      true
                                                      (recur (inc i)))))))]
                      (if done
                          (do (println "checksum =" checksum)
                              (println (str "Pfannkuchen(" n ") = " maxflips)))
                          (recur checksum maxflips (- sign)))))))

(run (if (seq *command-line-args*)
         (Long/parseLong (first *command-line-args*))
         7))
