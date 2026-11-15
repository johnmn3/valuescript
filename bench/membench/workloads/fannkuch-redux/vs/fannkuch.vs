;; fannkuch-redux — Track 1 (optional row). Variant:
;; rules-faithful. The Benchmarks Game task per the C
;; reference's spec: rotation-counter permutation order,
;; prefix flips until the first element is 1, alternating
;; checksum, maximum flips. int-arrays for perm/work/count.
(ns fannkuch)

(def args (filter #(not= "--" %) *command-line-args*))
(def n (if (seq args) (parse-long (first args)) 7))
(def perm (int-array n))
(def work (int-array n))
(def counts (int-array n))
(loop [i 0]
  (when (< i n)
    (aset perm i i)
    (recur (inc i))))

(def checksum (atom 0))
(def maxflips (atom 0))

(loop [sign 1]
  (let [first (aget perm 0)]
    (when (not (zero? first))
      (loop [i 0]
        (when (< i n)
          (aset work i (aget perm i))
          (recur (inc i))))
      (let [flips (loop [flips 0 f first]
                    (if (zero? f)
                      flips
                      (do (loop [lo 0 hi f]
                            (when (< lo hi)
                              (let [t (aget work lo)]
                                (aset work lo (aget work hi))
                                (aset work hi t)
                                (recur (inc lo) (dec hi)))))
                          (recur (inc flips) (aget work 0)))))]
        (swap! checksum + (* sign flips))
        (when (> flips @maxflips) (reset! maxflips flips))))
    (let [done (loop [i 1]
                 (let [head (aget perm 0)]
                   (loop [k 0]
                     (when (< k i)
                       (aset perm k (aget perm (inc k)))
                       (recur (inc k))))
                   (aset perm i head)
                   (aset counts i (inc (aget counts i)))
                   (cond
                     (<= (aget counts i) i) false
                     :else (do (aset counts i 0)
                               (if (>= (inc i) n)
                                 true
                                 (recur (inc i)))))))]
      (if done
        (do (println "checksum =" @checksum)
            (println (str "Pfannkuchen(" n ") = " @maxflips)))
        (recur (- sign))))))
