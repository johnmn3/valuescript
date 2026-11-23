(defn run-sched [blocks]
  (let [w (int-array 64)]
    (loop [b 0]
      (when (< b blocks)
        (loop [t 0] (when (< t 16) (aset w t (bit-or (* (+ b t) 2654435) 0)) (recur (+ t 1))))
        (loop [t 16]
          (when (< t 64)
            (let [x (aget w (- t 15)) y (aget w (- t 2))
                  s0 (bit-xor (bit-or (unsigned-bit-shift-right x 7) (bit-shift-left x 25)) (unsigned-bit-shift-right x 3))
                  s1 (bit-xor (bit-or (unsigned-bit-shift-right y 17) (bit-shift-left y 15)) (unsigned-bit-shift-right y 10))]
              (aset w t (bit-or (+ (+ (aget w (- t 16)) s0) (+ (aget w (- t 7)) s1)) 0)))
            (recur (+ t 1))))
        (recur (+ b 1))))
    (aget w 63)))
(let [n (js/parseInt (first *command-line-args*)) t0 (System/currentTimeMillis) r (run-sched n)]
  (println "sched" n r (- (System/currentTimeMillis) t0) "ms"))
