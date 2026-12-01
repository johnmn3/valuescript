;; U4 step 1, the hand gate: (:a r) on a defrecord instance, today's generic get against a VIEW READ over the persistent
;; layout as it lies today — root → its one bitmap node (address @ root+277) → the field's 64-B value slot at its fixed
;; place in the node (R [a b]: :vs-type @317, :a @398, :b @473; the slot's block address @ slot+16) → the number's payload.
;; The record's type is checked once a read by the :vs-type entry's block address (the same for every R instance).
(defrecord R [a b])
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn today [r n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn today-b [r n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b r))) acc)))
;; the type's mark, read once from an instance (the emitter would hold it in its type table)
(defn mark-of [r] (mmap/i32 (+ (mmap/i32 (+ (long (vs.core/rt-addr r)) 277)) 346)))   ;; :vs-type's slot @317+4+9+4 = 334, its address @+16 = 350? see CHECK
(defn view-a [r n mark aoff]
  (let [root (long (vs.core/rt-addr r))]
    (loop [i 0 acc 0]
      (if (< i n)
        (let [node (mmap/i32 (+ root 277))]
          (if (= (mmap/i32 (+ node 350)) mark)
            (let [vb (mmap/i32 (+ node aoff))]
              (recur (inc i) (+ acc (mmap/i32 (+ vb 16)))))
            -1))
        acc))))
(defn row [nm n g one]
  (g) (g)
  (let [ts (loop [i 0 acc []] (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [r a] (allocs one)]
    (println "ROW" nm "ns/read med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/read" (/ (double a) n) "=" r)))
(let [r (R. 5 2) r2 (R. 70000 2) n 100000
      node (mmap/i32 (+ (long (vs.core/rt-addr r)) 277))
      ;; entry e @ p: [klen][kbytes][vlen][slot]; slot = p + 4 + klen + 4; the value block's address @ slot + 16
      slot-t (+ 317 4 9 4) slot-a (+ 398 4 3 4) slot-b (+ 473 4 3 4)
      mark (mmap/i32 (+ node slot-t 16))
      va (mmap/i32 (+ node slot-a 16)) vb (mmap/i32 (+ node slot-b 16))
      va2 (mmap/i32 (+ (mmap/i32 (+ (long (vs.core/rt-addr r2)) 277)) slot-a 16))]
  (println "CHECK slots" slot-t slot-a slot-b "mark" mark "a-block" va "type-word" (mmap/i32 va) "payload@16" (mmap/i32 (+ va 16))
           "| b payload" (mmap/i32 (+ vb 16)) "| 70000's block type-word" (mmap/i32 va2) "payload@16" (mmap/i32 (+ va2 16)))
  (println "ANSWERS" (today r n) (view-a r n mark (+ slot-a 16)) (today-b r n) (view-a r n mark (+ slot-b 16)) (today r2 10) (view-a r2 10 mark (+ slot-a 16)))
  (row "(:a r) today" n #(today r n) #(today r n))
  (row "(:a r) view read, type checked" n #(view-a r n mark (+ slot-a 16)) #(view-a r n mark (+ slot-a 16)))
  (println "DONE"))
