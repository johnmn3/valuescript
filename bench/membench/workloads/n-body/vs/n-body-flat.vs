;; n-body-flat — the S5b spike (membench-shootout-2026-10-26 §5): the SAME algorithm, float protocol and output as
;; n-body/vs/n-body.vs, but the body state is ONE flat double-array of 35 doubles (5 bodies × [x y z vx vy vz mass])
;; read and written by aget / aset, the way the C / Rust / Go ports carry it — instead of a persistent vector of
;; seven-element vectors rebuilt by assoc each step. No per-body or per-step block is allocated; the array is mutated
;; in place. Output byte-identical to the stock port and the C reference at the same step count (verified by the diag
;; oracle). This is a rules-faithful numeric port the same way the stock one is — the representation is flat, which the
;; Benchmarks Game permits for every compiled column.
(ns n-body-flat)

(def solar-mass (* 4.0 3.141592653589793 3.141592653589793))
(def days-per-year 365.24)
(def NB 5)
(def W 7)   ;; x y z vx vy vz mass

(defn init []
  (let [b (double-array (* NB W))]
    ;; sun
    (aset b 6 solar-mass)
    ;; jupiter
    (aset b 7 4.84143144246472090e+00) (aset b 8 -1.16032004402742839e+00) (aset b 9 -1.03622044471123109e-01)
    (aset b 10 (* 1.66007664274403694e-03 days-per-year)) (aset b 11 (* 7.69901118419740425e-03 days-per-year))
    (aset b 12 (* -6.90460016972063023e-05 days-per-year)) (aset b 13 (* 9.54791938424326609e-04 solar-mass))
    ;; saturn
    (aset b 14 8.34336671824457987e+00) (aset b 15 4.12479856412430479e+00) (aset b 16 -4.03523417114321381e-01)
    (aset b 17 (* -2.76742510726862411e-03 days-per-year)) (aset b 18 (* 4.99852801234917238e-03 days-per-year))
    (aset b 19 (* 2.30417297573763929e-05 days-per-year)) (aset b 20 (* 2.85885980666130812e-04 solar-mass))
    ;; uranus
    (aset b 21 1.28943695621391310e+01) (aset b 22 -1.51111514016986312e+01) (aset b 23 -2.23307578892655734e-01)
    (aset b 24 (* 2.96460137564761618e-03 days-per-year)) (aset b 25 (* 2.37847173959480950e-03 days-per-year))
    (aset b 26 (* -2.96589568540237556e-05 days-per-year)) (aset b 27 (* 4.36624404335156298e-05 solar-mass))
    ;; neptune
    (aset b 28 1.53796971148509165e+01) (aset b 29 -2.59193146099879641e+01) (aset b 30 1.79258772950371181e-01)
    (aset b 31 (* 2.68067772490389322e-03 days-per-year)) (aset b 32 (* 1.62824170038242295e-03 days-per-year))
    (aset b 33 (* -9.51592254519715870e-05 days-per-year)) (aset b 34 (* 5.15138902046611451e-05 solar-mass))
    ;; offset momentum: the sun's velocity cancels the total
    (let [px (loop [i 0 s 0.0] (if (< i NB) (recur (inc i) (+ s (* (aget b (+ (* i W) 3)) (aget b (+ (* i W) 6))))) s))
          py (loop [i 0 s 0.0] (if (< i NB) (recur (inc i) (+ s (* (aget b (+ (* i W) 4)) (aget b (+ (* i W) 6))))) s))
          pz (loop [i 0 s 0.0] (if (< i NB) (recur (inc i) (+ s (* (aget b (+ (* i W) 5)) (aget b (+ (* i W) 6))))) s))]
      (aset b 3 (/ (- px) solar-mass))
      (aset b 4 (/ (- py) solar-mass))
      (aset b 5 (/ (- pz) solar-mass)))
    b))

(defn advance [b dt]
  (loop [i 0]
    (when (< i NB)
      (let [oi (* i W)]
        (loop [j (inc i)]
          (when (< j NB)
            (let [oj (* j W)
                  dx (- (aget b (+ oi 0)) (aget b (+ oj 0)))
                  dy (- (aget b (+ oi 1)) (aget b (+ oj 1)))
                  dz (- (aget b (+ oi 2)) (aget b (+ oj 2)))
                  d2 (+ (* dx dx) (* dy dy) (* dz dz))
                  mag (/ dt (* d2 (Math/sqrt d2)))
                  mi (aget b (+ oi 6)) mj (aget b (+ oj 6))]
              (aset b (+ oi 3) (- (aget b (+ oi 3)) (* dx mj mag)))
              (aset b (+ oi 4) (- (aget b (+ oi 4)) (* dy mj mag)))
              (aset b (+ oi 5) (- (aget b (+ oi 5)) (* dz mj mag)))
              (aset b (+ oj 3) (+ (aget b (+ oj 3)) (* dx mi mag)))
              (aset b (+ oj 4) (+ (aget b (+ oj 4)) (* dy mi mag)))
              (aset b (+ oj 5) (+ (aget b (+ oj 5)) (* dz mi mag))))
            (recur (inc j)))))
      (recur (inc i))))
  (loop [i 0]
    (when (< i NB)
      (let [oi (* i W)]
        (aset b (+ oi 0) (+ (aget b (+ oi 0)) (* dt (aget b (+ oi 3)))))
        (aset b (+ oi 1) (+ (aget b (+ oi 1)) (* dt (aget b (+ oi 4)))))
        (aset b (+ oi 2) (+ (aget b (+ oi 2)) (* dt (aget b (+ oi 5))))))
      (recur (inc i))))
  b)

(defn energy [b]
  (loop [i 0 e 0.0]
    (if (< i NB)
      (let [oi (* i W)
            e2 (+ e (* 0.5 (aget b (+ oi 6))
                       (+ (* (aget b (+ oi 3)) (aget b (+ oi 3)))
                          (* (aget b (+ oi 4)) (aget b (+ oi 4)))
                          (* (aget b (+ oi 5)) (aget b (+ oi 5))))))
            e3 (loop [j (inc i) acc e2]
                 (if (< j NB)
                   (let [oj (* j W)
                         dx (- (aget b (+ oi 0)) (aget b (+ oj 0)))
                         dy (- (aget b (+ oi 1)) (aget b (+ oj 1)))
                         dz (- (aget b (+ oi 2)) (aget b (+ oj 2)))]
                     (recur (inc j)
                            (- acc (/ (* (aget b (+ oi 6)) (aget b (+ oj 6)))
                                      (Math/sqrt (+ (* dx dx) (* dy dy) (* dz dz)))))))
                   acc))]
        (recur (inc i) e3))
      e)))

(def args (filter #(not= "--" %) *command-line-args*))
(def steps (if (seq args) (parse-long (first args)) 1000))
(def bodies (init))
(println (format "%.9f" (energy bodies)))
(loop [s 0] (when (< s steps) (advance bodies 0.01) (recur (inc s))))
(println (format "%.9f" (energy bodies)))
