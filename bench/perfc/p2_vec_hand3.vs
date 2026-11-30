;; p2_vec_hand3 — wave-8 P2 / U5(a) THE VECTOR DOOR, hand gate WITH the per-slot check (the 5.7 ns shape, p2_vec_hand2.vs, left it
;; out). A slot's INNER_OFFSET is read as this slab's block only where eve_slot_resolve's local case holds (kernel eve.vs
;; eve_slot_resolve): its page-CID (16 B @0) nonzero, INNER_OFFSET (@16) at or past the slab header (65536), the region not recorded
;; foreign (alloc.vs region_in_foreign_run: the list root @176 is 0 or 1 when no foreign run exists, else the region's bit), and the
;; region base (65536 + ((inner - 65536) & ~0xFFFFF), REGION_SIZE 1 MB) carrying 'PAGE' (1346455365) and the slot's page-CID at +4.
;; Every slot read is checked — the trie slots and each element slot. A slot that fails, or an element that is not an INT32 block
;; (type -791621423 @0, payload @16), takes the ordinary path, (nth v j), with the same answer. OMITTED: the memory-size bound on
;; INNER_OFFSET (no .vs spelling; the kernel's check is inner <= memory - 32).
;;   VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_vec_hand3.vs 100000
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

;; the block the slot at s names when it is local by eve_slot_resolve's test, else 0 (inlined at every use below by hand:
;; a defn would be a call the door does not make)
(defn reduce-checked [n v]
  (let [r (long (vs.core/rt-addr v))
        cnt (long (mmap/i32 (+ r 257)))
        tstart (- cnt (long (mmap/i32 (+ r 265))))]
    (loop [k 0 acc 0]
      (if (< k (quot n 1000))
        (recur (inc k)
               (loop [j 0 a acc lf 0]
                 (if (< j cnt)
                   (let [;; the leaf, once per 32 elements (or at the tail): the slot that names it, checked
                         lf2 (if (or (= 0 (bit-and j 31)) (= j tstart))
                               (let [s (if (>= j tstart)
                                         (+ r 273)
                                         (+ (let [ts (+ r 337) ti (long (mmap/i32 (+ ts 16))) tb (+ 65536 (bit-and (- ti 65536) -1048576))]
                                              (if (and (>= ti 65536) (<= (mmap/load-i32 176) 1) (= (mmap/i32 tb) 1346455365)
                                                       (= (mmap/i64 (+ tb 4)) (mmap/i64 ts)) (= (mmap/i64 (+ tb 12)) (mmap/i64 (+ ts 8)))
                                                       (not (and (= 0 (mmap/i64 ts)) (= 0 (mmap/i64 (+ ts 8))))))
                                                ti 0))
                                            (+ 265 (* 64 (bit-shift-right j 5)))))
                                     i (long (mmap/i32 (+ s 16))) b (+ 65536 (bit-and (- i 65536) -1048576))]
                                 (if (and (> s 65536) (>= i 65536) (<= (mmap/load-i32 176) 1) (= (mmap/i32 b) 1346455365)
                                          (= (mmap/i64 (+ b 4)) (mmap/i64 s)) (= (mmap/i64 (+ b 12)) (mmap/i64 (+ s 8)))
                                          (not (and (= 0 (mmap/i64 s)) (= 0 (mmap/i64 (+ s 8))))))
                                   i 0))
                               lf)
                         off (if (>= j tstart) (- j tstart) (bit-and j 31))
                         s (+ lf2 (+ 265 (* 64 off)))
                         e (long (mmap/i32 (+ s 16)))
                         b (+ 65536 (bit-and (- e 65536) -1048576))
                         x (if (and (> lf2 0) (>= e 65536) (<= (mmap/load-i32 176) 1) (= (mmap/i32 b) 1346455365)
                                    (= (mmap/i64 (+ b 4)) (mmap/i64 s)) (= (mmap/i64 (+ b 12)) (mmap/i64 (+ s 8)))
                                    (not (and (= 0 (mmap/i64 s)) (= 0 (mmap/i64 (+ s 8)))))
                                    (= (mmap/i32 e) -791621423))
                             (mmap/i32 (+ e 16))
                             (long (nth v j)))]          ;; the ordinary path (long-held for the gate; the built door holds the row to a Long by rt-long-of)
                     (recur (inc j) (+ a x) lf2))
                   a)))
        acc))))
(defn reduce-row [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))

(let [n (parse-long (first *command-line-args*))
      v (vec (range 1000))]
  (row "vec-reduce-row" n #(reduce-row n v))
  (row "vec-reduce-checked-hand" n #(reduce-checked n v))
  (println "DONE"))
