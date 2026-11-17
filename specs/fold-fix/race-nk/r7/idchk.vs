(ns idchk)
(let [b (mmap/reserve! 64)]
  (mmap/u8! b 65) (mmap/u8! (+ b 1) 98) (mmap/u8! (+ b 2) 104) (mmap/u8! (+ b 3) 97)
  (let [s1 (mmap/bytes b 4) s2 (mmap/bytes b 4) v1 [1 2 3 4] v2 (vec (list 1 2 3 4))]
    (println "IDCHK strings identical?" (identical? s1 s2) "addrs" (vs.core/rt-addr s1) (vs.core/rt-addr s2)
             "vectors identical?" (identical? v1 v2) "=" (= v1 v2))))
