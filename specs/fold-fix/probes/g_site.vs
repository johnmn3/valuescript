(in-ns 'vs.core)
(defn prog-h-fold-site [rf slice-fn slices init rerun]
  (let [unit (fn [slice]
               (try
                 [0 (slice-fn slice)]
                 (catch :default e
                   (if (rt-ident? (-c2-get3 (if (rt-map? e) (-c2-get3 e :data (rt-nil)) (rt-nil))
                                            :vs.fold/deopt
                                            (rt-nil))
                                  prog-h-fold-deopt-mark)
                     [2 (rt-nil)]
                     [1 e]))))
        runner (if (rt-nil? (deref prog-h-fold-cache))
                 unit
                 (fn [slice]
                   (let [k (prog-h-fold-slice-key slice-fn slice)]
                     (if (rt-nil? k)
                       (unit slice)
                       (let [hit (prog--get--2 (deref prog-h-fold-cache) k)]
                         (if (rt-nil? hit)
                           (let [u (unit slice)]
                             (if (= (prog--nth--2 u 0) 0)
                               (prog--swap!--2 prog-h-fold-cache
                                               (fn [m] (prog--assoc--3 m k (prog--nth--2 u 1)))))
                             u)
                           [0 hit]))))))
        units (prog--thread-pmap-chunks--2 runner slices)]
    (loop [i 0
           acc init]
      (if (< i (rt-vcount units))
        (let [u (prog--nth--2 units i)
              code (prog--nth--2 u 0)]
          (if (= code 2)
            (rerun)
            (if (= code 1)
              (throw (prog--nth--2 u 1))
              (let [r (rt-call2 rf acc (prog--nth--2 u 1))]
                (if (prog-h-reduced? r)
                  (frame-slot-offset r 0)
                  (recur (+ i 1) r))))))
        acc))))
(in-ns 'vs.analyzer)
(defn f6-direct-engine [site slices orig]
  (let [c (f6-direct-sym "c__f6")
        fn-sym (f6-direct-sym "fn")]
    (f6-direct-l6 (f6-direct-core "prog-h-fold-site")
                  (form-nth site 1)
                  (f6-direct-l3 fn-sym (make-vector (accumulator-1 c)) (f6-direct-l2 (form-nth (form-nth site 3) 1) c))
                  slices
                  (form-nth site 2)
                  (f6-direct-l3 fn-sym (make-vector (reader-accum-new)) orig))))

