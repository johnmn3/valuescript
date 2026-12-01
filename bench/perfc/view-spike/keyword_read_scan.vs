;; U4 step 1, hand gate 2: THE KEYWORD READ OF A ONE-NODE MAP — no schema, no cached place, no type mark. For (:k x) with
;; a literal keyword the key's canonical bytes ([1][":k"]) are compile-time constants, so the read is: x is a map root
;; (tag 0xED @256) → its node (address @ root+277) has no child (node_bm @265 = 0) → walk its dc inline entries
;; ([klen][key][vlen][64-B slot], always on entry boundaries) comparing klen and the key's words → the slot's block
;; (address @ slot+16) → an INT32 block's payload (type word -791621423) as a long. Anything else is today's get.
(defrecord R [a b])
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(def KA (+ 1 (* 256 58) (* 65536 97)))    ;; [1][":a"]
(def KB (+ 1 (* 256 58) (* 65536 98)))    ;; [1][":b"]
(defn today-a [r n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn today-b [r n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b r))) acc)))
;; ONE FLAT LOOP a row, every variable a long (i the read, acc the sum, p the entry in hand, e its index — -1 between
;; reads — dc the node's entry count): a helper defn called a read, and a nested loop whose answer (an address, past 65,535)
;; crosses a join, both leave the typed path — the first two cuts of this program measured 1,897 ns / 4 allocations and
;; 924 ns / 3 allocations a read for exactly that. KW3: the key's klen-3 word ([1][":k"] in the low 24 bits). A map this
;; shape does not serve (a child node, another tag, a value that is no INT32 block) reads by today's get, in the same loop.
(defmacro scan-loop [x n kw3 kw]
  `(let [x# ~x
         root# (long (vs.core/rt-addr x#))
         map?# (if (> root# 65535) (= (mmap/u8 (+ root# 256)) 237) false)]
     (loop [i# 0 acc# 0 p# 0 e# -1 dc# 0]
       (if (< e# 0)
         (if (< i# ~n)
           (if map?#
             (let [node# (mmap/i32 (+ root# 277))]
               (if (= (mmap/i32 (+ node# 265)) 0)
                 (let [b0# (bit-and (mmap/i32 (+ node# 261)) 4294967295)
                       b1# (- b0# (bit-and (bit-shift-right b0# 1) 1431655765))
                       b2# (+ (bit-and b1# 858993459) (bit-and (bit-shift-right b1# 2) 858993459))
                       b3# (bit-and (+ b2# (bit-shift-right b2# 4)) 252645135)
                       d# (bit-and (bit-shift-right (* b3# 16843009) 24) 255)]
                   (recur i# acc# (+ node# 269 (* 16 d#)) 0 d#))
                 (recur (inc i#) (+ acc# (long (~kw x#))) 0 -1 0)))
             (recur (inc i#) (+ acc# (long (~kw x#))) 0 -1 0))
           acc#)
         (if (< e# dc#)
           (let [kl# (mmap/i32 p#)]
             (if (if (= kl# 3) (= (bit-and (mmap/i32 (+ p# 4)) 16777215) ~kw3) false)
               (let [vb# (mmap/i32 (+ p# 4 kl# 4 16))]
                 (if (= (mmap/i32 vb#) -791621423)
                   (recur (inc i#) (+ acc# (mmap/i32 (+ vb# 16))) 0 -1 0)
                   (recur (inc i#) (+ acc# (long (~kw x#))) 0 -1 0)))
               (recur i# acc# (+ p# 8 kl# (mmap/i32 (+ p# 4 kl#))) (inc e#) dc#)))
           (recur (inc i#) (+ acc# (long (~kw x#))) 0 -1 0))))))
(defn scan-a [r n] (scan-loop r n 6371841 :a))
(defn scan-b [r n] (scan-loop r n 6437377 :b))
(defn row [nm n g one]
  (g) (g)
  (let [ts (loop [i 0 acc []] (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [r a] (allocs one)]
    (println "ROW" nm "ns/read med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/read" (/ (double a) n) "=" r)))
(let [r (R. 5 2) m {:a 1 :b 2 :c 3} m8 {:p 1 :q 2 :r 3 :s 4 :t 5 :u 6 :v 7 :b 8} n 100000]
  (println "KW3" KA KB)
  (println "ANSWERS record :a" (today-a r n) (scan-a r n) "| map :b" (today-b m n) (scan-b m n) "| 8-key map :b" (today-b m8 n) (scan-b m8 n)
           "| a 70000 field" (today-a (R. 70000 1) 10) (scan-a (R. 70000 1) 10) "| a string-keyed map" (try (scan-a {"a" 1 :a 4} 10) (catch Exception e :threw)))
  (row "record-field (:a r) today" n #(today-a r n) #(today-a r n))
  (row "record-field (:a r) scan" n #(scan-a r n) #(scan-a r n))
  (row "kw-lookup (:b m) today" n #(today-b m n) #(today-b m n))
  (row "kw-lookup (:b m) scan" n #(scan-b m n) #(scan-b m n))
  (row "8-key map (:b m8) today" n #(today-b m8 n) #(today-b m8 n))
  (row "8-key map (:b m8) scan" n #(scan-b m8 n) #(scan-b m8 n))
  (println "DONE"))
