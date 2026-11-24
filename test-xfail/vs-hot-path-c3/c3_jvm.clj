;; L20 C3, the JVM between A and B (c3-cross-process.sh): joins A's domain through eve's own JVM path, reads each block's
;; word and checks it is eve's for the type's name (eve.deftype.registry: the type-id byte, the name hash's 24 bits above).
;; Args: base, then A's three block offsets.
(require '[eve.deftype-proto.alloc :as alloc] '[eve.slab-io :as slab] '[eve.deftype.registry :as reg])
(let [[base & offs] *command-line-args*
      sio (alloc/mmap-domain-sio! base {:create? false})
      rows (map (fn [o nm]
                    (let [w (slab/read-i32 sio (parse-long o) 0)
                          e (unchecked-int (bit-or (reg/type-id-of nm) (bit-shift-left (reg/name-hash-of nm) 8)))]
                         [nm w e (= w e)]))
                offs ["vs-hot-path.c3/T1" "vs-hot-path.c3/T2" "vs-hot-path.c3/T3"])]
     (doseq [[nm w e ok] rows] (println "C3 JVM" nm "block word" w "eve's" e (if ok "MATCH" "MISMATCH")))
     (println (if (every? #(nth % 3) rows) "C3 JVM PASS" "C3 JVM FAIL")))
