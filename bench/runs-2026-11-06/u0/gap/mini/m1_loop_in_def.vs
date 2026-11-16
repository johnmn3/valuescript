;; a loop written directly in a def's init (control: bench_mmap.vs's `(def futures (loop …))` shape)
(def e (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out i)))))
(println e)
