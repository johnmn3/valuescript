;; n-body — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Float protocol:
;; same operations, same order as the C reference. Bodies are
;; double-arrays [x y z vx vy vz mass].
;;
;; Run: clojure -M n_body.clj [steps]

(ns n-body (:require [clojure.math :as math]))

(def ^:const solar-mass (* 4.0 math/PI math/PI))
(def ^:const days-per-year 365.24)

(defn init-bodies []
      (let [mk (fn [x y z vx vy vz m] (double-array [x y z vx vy vz m]))
            b [(mk 0.0 0.0 0.0 0.0 0.0 0.0 solar-mass)
               (mk 4.84143144246472090e+00 -1.16032004402742839e+00 -1.03622044471123109e-01
                   1.66007664274403694e-03 7.69901118419740425e-03 -6.90460016972063023e-05
                   (* 9.54791938424326609e-04 solar-mass))
               (mk 8.34336671824457987e+00 4.12479856412430479e+00 -4.03523417114321381e-01
                   -2.76742510726862411e-03 4.99852801234917238e-03 2.30417297573763929e-05
                   (* 2.85885980666130812e-04 solar-mass))
               (mk 1.28943695621391310e+01 -1.51111514016986312e+01 -2.23307578892655734e-01
                   2.96460137564761618e-03 2.37847173959480950e-03 -2.96589568540237556e-05
                   (* 4.36624404335156298e-05 solar-mass))
               (mk 1.53796971148509165e+01 -2.59193146099879641e+01 1.79258772950371181e-01
                   2.68067772490389322e-03 1.62824170038242295e-03 -9.51592254519715870e-05
                   (* 5.15138902046611451e-05 solar-mass))]]
           (doseq [i (range 1 5)]
                  (let [^doubles body (nth b i)]
                       (aset body 3 (* (aget body 3) days-per-year))
                       (aset body 4 (* (aget body 4) days-per-year))
                       (aset body 5 (* (aget body 5) days-per-year))))
           (let [[px py pz] (reduce (fn [[px py pz] ^doubles body]
                                        [(+ px (* (aget body 3) (aget body 6)))
                                         (+ py (* (aget body 4) (aget body 6)))
                                         (+ pz (* (aget body 5) (aget body 6)))])
                                    [0.0 0.0 0.0] b)
                 ^doubles sun (nth b 0)]
                (aset sun 3 (/ (- px) solar-mass))
                (aset sun 4 (/ (- py) solar-mass))
                (aset sun 5 (/ (- pz) solar-mass)))
           b))

(defn advance [b ^double dt]
      (doseq [i (range 5) j (range (inc i) 5)]
             (let [^doubles bi (nth b i) ^doubles bj (nth b j)
                   dx (- (aget bi 0) (aget bj 0))
                   dy (- (aget bi 1) (aget bj 1))
                   dz (- (aget bi 2) (aget bj 2))
                   d2 (+ (* dx dx) (* dy dy) (* dz dz))
                   mag (/ dt (* d2 (math/sqrt d2)))]
                  (aset bi 3 (- (aget bi 3) (* dx (aget bj 6) mag)))
                  (aset bi 4 (- (aget bi 4) (* dy (aget bj 6) mag)))
                  (aset bi 5 (- (aget bi 5) (* dz (aget bj 6) mag)))
                  (aset bj 3 (+ (aget bj 3) (* dx (aget bi 6) mag)))
                  (aset bj 4 (+ (aget bj 4) (* dy (aget bi 6) mag)))
                  (aset bj 5 (+ (aget bj 5) (* dz (aget bi 6) mag)))))
      (doseq [i (range 5)]
             (let [^doubles body (nth b i)]
                  (aset body 0 (+ (aget body 0) (* dt (aget body 3))))
                  (aset body 1 (+ (aget body 1) (* dt (aget body 4))))
                  (aset body 2 (+ (aget body 2) (* dt (aget body 5)))))))

(defn energy [b]
      (let [e (atom 0.0)]
           (doseq [i (range 5)]
                  (let [^doubles bi (nth b i)]
                       (swap! e + (* 0.5 (aget bi 6)
                                     (+ (* (aget bi 3) (aget bi 3))
                                        (* (aget bi 4) (aget bi 4))
                                        (* (aget bi 5) (aget bi 5)))))
                       (doseq [j (range (inc i) 5)]
                              (let [^doubles bj (nth b j)
                                    dx (- (aget bi 0) (aget bj 0))
                                    dy (- (aget bi 1) (aget bj 1))
                                    dz (- (aget bi 2) (aget bj 2))]
                                   (swap! e - (/ (* (aget bi 6) (aget bj 6))
                                                 (math/sqrt (+ (* dx dx) (* dy dy) (* dz dz)))))))))
           @e))

(defn -main [& args]
      (let [n (if (seq args) (Integer/parseInt (first args)) 1000)
            b (init-bodies)]
           (println (format "%.9f" (energy b)))
           (dotimes [_ n] (advance b 0.01))
           (println (format "%.9f" (energy b)))))

(apply -main *command-line-args*)
