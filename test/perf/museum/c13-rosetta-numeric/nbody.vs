(ns museum.nbody)
;; c13 Rosetta / benchmarks-game n-body, functional: five bodies as a vector of maps, every step builds new
;; velocities (pairwise reduce) then positions (mapv). Prints the energy before and after.
;; args: <steps>   units: steps

(def solar-mass (* 4.0 Math/PI Math/PI))
(def dpy 365.24)

(def bodies0
  [{:x 0.0 :y 0.0 :z 0.0 :vx 0.0 :vy 0.0 :vz 0.0 :m solar-mass}
   {:x 4.84143144246472090e+00 :y -1.16032004402742839e+00 :z -1.03622044471123109e-01
    :vx (* 1.66007664274403694e-03 dpy) :vy (* 7.69901118419740425e-03 dpy) :vz (* -6.90460016972063023e-05 dpy)
    :m (* 9.54791938424326609e-04 solar-mass)}
   {:x 8.34336671824457987e+00 :y 4.12479856412430479e+00 :z -4.03523417114321381e-01
    :vx (* -2.76742510726862411e-03 dpy) :vy (* 4.99852801234917238e-03 dpy) :vz (* 2.30417297573763929e-05 dpy)
    :m (* 2.85885980666130812e-04 solar-mass)}
   {:x 1.28943695621391310e+01 :y -1.51111514016986312e+01 :z -2.23307578892655734e-01
    :vx (* 2.96460137564761618e-03 dpy) :vy (* 2.37847173959480950e-03 dpy) :vz (* -2.96589568540237556e-05 dpy)
    :m (* 4.36624404335156298e-05 solar-mass)}
   {:x 1.53796971148509165e+01 :y -2.59193146099879641e+01 :z 1.79258772950371181e-01
    :vx (* 2.68067772490389322e-03 dpy) :vy (* 1.62824170038242295e-03 dpy) :vz (* -9.51592254519715870e-05 dpy)
    :m (* 5.15138902046611451e-05 solar-mass)}])

(defn offset-momentum [bodies]
  (let [[px py pz] (reduce (fn [[px py pz] {:keys [vx vy vz m]}] [(+ px (* vx m)) (+ py (* vy m)) (+ pz (* vz m))])
                           [0.0 0.0 0.0] bodies)]
    (update bodies 0 assoc :vx (/ (- px) solar-mass) :vy (/ (- py) solar-mass) :vz (/ (- pz) solar-mass))))

(defn energy [bodies]
  (let [n (count bodies)]
    (reduce + (for [i (range n)]
                (let [{:keys [x y z vx vy vz m]} (nth bodies i)]
                  (- (* 0.5 m (+ (* vx vx) (* vy vy) (* vz vz)))
                     (reduce + (for [j (range (inc i) n)]
                                 (let [b (nth bodies j) dx (- x (:x b)) dy (- y (:y b)) dz (- z (:z b))]
                                   (/ (* m (:m b)) (Math/sqrt (+ (* dx dx) (* dy dy) (* dz dz)))))))))))))

(defn advance [bodies dt]
  (let [n (count bodies)
        pairs (for [i (range n) j (range (inc i) n)] [i j])
        bodies (reduce (fn [bs [i j]]
                         (let [a (nth bs i) b (nth bs j)
                               dx (- (:x a) (:x b)) dy (- (:y a) (:y b)) dz (- (:z a) (:z b))
                               d2 (+ (* dx dx) (* dy dy) (* dz dz))
                               mag (/ dt (* d2 (Math/sqrt d2)))]
                           (-> bs
                               (assoc i (assoc a :vx (- (:vx a) (* dx (:m b) mag)) :vy (- (:vy a) (* dy (:m b) mag))
                                               :vz (- (:vz a) (* dz (:m b) mag))))
                               (assoc j (assoc b :vx (+ (:vx b) (* dx (:m a) mag)) :vy (+ (:vy b) (* dy (:m a) mag))
                                               :vz (+ (:vz b) (* dz (:m a) mag)))))))
                       bodies pairs)]
    (mapv (fn [b] (assoc b :x (+ (:x b) (* dt (:vx b))) :y (+ (:y b) (* dt (:vy b))) :z (+ (:z b) (* dt (:vz b)))))
          bodies)))

(defn run [n]
  (let [b0 (offset-momentum bodies0)
        b1 (nth (iterate #(advance % 0.01) b0) n)]
    [[(format "%.9f" (energy b0)) (format "%.9f" (energy b1))] n]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
