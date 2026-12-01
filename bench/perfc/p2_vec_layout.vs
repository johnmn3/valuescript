;; p2_vec_layout — wave-8 P2 / U5(a): read one vector's bytes the way a leaf door would, and print what is there, so the
;; hand gate is written against measured offsets (vec.vs: count @257, shift @261, tail_len @265, tail slot @273, trie slot
;; @337; a node's 32 slots @265, 64 B each; a slot's page-CID @0..15, INNER_OFFSET @16).
;;   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_vec_layout.vs
(defn w [a] (mmap/i32 a))
(let [v (vec (range 1000))
      r (long (vs.core/rt-addr v))
      tail (long (w (+ r 273 16)))
      trie (long (w (+ r 337 16)))
      leaf0 (long (w (+ trie 265 16)))]
  (println "root" r "count" (w (+ r 257)) "shift" (w (+ r 261)) "tail_len" (w (+ r 265)))
  (println "tail slot cid words" (w (+ r 273)) (w (+ r 277)) (w (+ r 281)) (w (+ r 285)) "inner" tail)
  (println "trie" trie "trie slot cid words" (w (+ r 337)) (w (+ r 341)))
  (println "trie child0 slot cid" (w (+ trie 265)) (w (+ trie 269)) "inner" leaf0)
  (let [s (+ leaf0 265 (* 64 5))
        e (long (w (+ s 16)))]
    (println "leaf0 slot5 cid words" (w s) (w (+ s 4)) (w (+ s 8)) (w (+ s 12)) "inner" e)
    (println "element block words @0 @4 @8 @12 @16 @20" (w e) (w (+ e 4)) (w (+ e 8)) (w (+ e 12)) (w (+ e 16)) (w (+ e 20)))
    (println "element block words @256 @260 @264 @268" (w (+ e 256)) (w (+ e 260)) (w (+ e 264)) (w (+ e 268)))
    (println "nth 5 is" (nth v 5) "its rt-addr" (vs.core/rt-addr (nth v 5)))))
