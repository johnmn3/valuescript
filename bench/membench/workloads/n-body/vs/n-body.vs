;; n-body — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful (persistent
;; vectors of [x y z vx vy vz mass] — the way this program is
;; written in VS). Float protocol: same operations, same order as
;; the C reference (see ../c/n-body.c).
(ns n-body)

(def solar-mass (* 4.0 3.141592653589793 3.141592653589793))
(def days-per-year 365.24)

(defn scale-velocities [b]
  (loop [i 1 out b]
    (if (< i 5)
      (let [body (nth out i)]
        (recur (inc i)
               (assoc out i
                      (assoc body
                             3 (* (nth body 3) days-per-year)
                             4 (* (nth body 4) days-per-year)
                             5 (* (nth body 5) days-per-year)))))
      out)))

(defn offset-momentum [b]
  (let [p (loop [i 0 px 0.0 py 0.0 pz 0.0]
            (if (< i 5)
              (let [body (nth b i)]
                (recur (inc i)
                       (+ px (* (nth body 3) (nth body 6)))
                       (+ py (* (nth body 4) (nth body 6)))
                       (+ pz (* (nth body 5) (nth body 6)))))
              [px py pz]))
        sun (nth b 0)]
    (assoc b 0 (assoc sun
                      3 (/ (- (nth p 0)) solar-mass)
                      4 (/ (- (nth p 1)) solar-mass)
                      5 (/ (- (nth p 2)) solar-mass)))))

(defn init-bodies []
  (offset-momentum
   (scale-velocities
    [[0.0 0.0 0.0 0.0 0.0 0.0 solar-mass]
     [4.84143144246472090e+00 -1.16032004402742839e+00 -1.03622044471123109e-01
      1.66007664274403694e-03 7.69901118419740425e-03 -6.90460016972063023e-05
      (* 9.54791938424326609e-04 solar-mass)]
     [8.34336671824457987e+00 4.12479856412430479e+00 -4.03523417114321381e-01
      -2.76742510726862411e-03 4.99852801234917238e-03 2.30417297573763929e-05
      (* 2.85885980666130812e-04 solar-mass)]
     [1.28943695621391310e+01 -1.51111514016986312e+01 -2.23307578892655734e-01
      2.96460137564761618e-03 2.37847173959480950e-03 -2.96589568540237556e-05
      (* 4.36624404335156298e-05 solar-mass)]
     [1.53796971148509165e+01 -2.59193146099879641e+01 1.79258772950371181e-01
      2.68067772490389322e-03 1.62824170038242295e-03 -9.51592254519715870e-05
      (* 5.15138902046611451e-05 solar-mass)]])))

(defn advance-pair [b i j dt]
  (let [bi (nth b i) bj (nth b j)
        dx (- (nth bi 0) (nth bj 0))
        dy (- (nth bi 1) (nth bj 1))
        dz (- (nth bi 2) (nth bj 2))
        d2 (+ (* dx dx) (* dy dy) (* dz dz))
        mag (/ dt (* d2 (Math/sqrt d2)))
        bi2 (assoc bi
                   3 (- (nth bi 3) (* (* dx (nth bj 6)) mag))
                   4 (- (nth bi 4) (* (* dy (nth bj 6)) mag))
                   5 (- (nth bi 5) (* (* dz (nth bj 6)) mag)))
        bj2 (assoc bj
                   3 (+ (nth bj 3) (* (* dx (nth bi 6)) mag))
                   4 (+ (nth bj 4) (* (* dy (nth bi 6)) mag))
                   5 (+ (nth bj 5) (* (* dz (nth bi 6)) mag)))]
    (assoc b i bi2 j bj2)))

(defn advance [b dt]
  (let [b2 (loop [i 0 out b]
             (if (< i 5)
               (recur (inc i)
                      (loop [j (inc i) out2 out]
                        (if (< j 5)
                          (recur (inc j) (advance-pair out2 i j dt))
                          out2)))
               out))]
    (loop [i 0 out b2]
      (if (< i 5)
        (let [body (nth out i)]
          (recur (inc i)
                 (assoc out i
                        (assoc body
                               0 (+ (nth body 0) (* dt (nth body 3)))
                               1 (+ (nth body 1) (* dt (nth body 4)))
                               2 (+ (nth body 2) (* dt (nth body 5)))))))
        out))))

(defn energy [b]
  (loop [i 0 e 0.0]
    (if (< i 5)
      (let [bi (nth b i)
            e2 (+ e (* 0.5 (nth bi 6)
                       (+ (* (nth bi 3) (nth bi 3))
                          (* (nth bi 4) (nth bi 4))
                          (* (nth bi 5) (nth bi 5)))))
            e3 (loop [j (inc i) acc e2]
                 (if (< j 5)
                   (let [bj (nth b j)
                         dx (- (nth bi 0) (nth bj 0))
                         dy (- (nth bi 1) (nth bj 1))
                         dz (- (nth bi 2) (nth bj 2))]
                     (recur (inc j)
                            (- acc (/ (* (nth bi 6) (nth bj 6))
                                      (Math/sqrt (+ (* dx dx) (* dy dy) (* dz dz)))))))
                   acc))]
        (recur (inc i) e3))
      e)))

(def args (filter #(not= "--" %) *command-line-args*))
(def steps (if (seq args) (parse-long (first args)) 1000))
(def bodies (init-bodies))
(println (format "%.9f" (energy bodies)))
(def bodies-after
  (loop [s 0 b bodies]
    (if (< s steps) (recur (inc s) (advance b 0.01)) b)))
(println (format "%.9f" (energy bodies-after)))
