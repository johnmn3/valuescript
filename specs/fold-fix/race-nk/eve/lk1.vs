(ns lk1)
(def ^:private LOCKS 65536)
(def ^:private lock-table (mmap/reserve! (* 16 LOCKS)))
(defn- lock-slot
  "x's slot: found by its key, or claimed for it"
  [x]
  (let [a (vs.core/rt-addr x)
        k (if (zero? a) -2147483648 a)]
    (loop [i (unsigned-bit-shift-right (bit-and (* k 2654435761) 0xFFFFFFFF) 16) n 0]
      (when (>= n LOCKS) (throw (ex-info "eve.host/locking: no lock slot left" {:slots LOCKS})))
      (let [s (+ lock-table (* 16 i))
            w (mmap/load-i32 s)]
        (cond (= w k) s
              (and (zero? w) (let [c (mmap/cas-i32! s 0 k)] (or (zero? c) (= c k)))) s
              :else (recur (bit-and (inc i) (dec LOCKS)) (inc n)))))))
(println "LK" (some? (lock-slot [1 2])) (= (lock-slot :a) (lock-slot :a)))
