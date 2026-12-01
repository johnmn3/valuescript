;; p2_vec_hand — wave-8 P2 / U5(a) hand gate: `(nth v i)` / `(reduce + acc v)` over a persistent vector whose consumer wants a long,
;; written by hand as a LEAF DOOR would emit it. Layout read at the pin (p2_vec_layout.vs, vec.vs): root count @257, shift @261,
;; tail_len @265, tail slot @273, trie slot @337; a node's 32 slots @265, 64 B each; a slot's INNER_OFFSET @16; an element is an
;; INT32 block (type word -791621423 @0, payload @16). The leaf is found once per 32 elements (the door's work, done here by a trie
;; walk of raw loads); each element is two loads and a type test. WHAT THE HAND SHAPE OMITS: the per-slot residency check
;; (eve_slot_resolve: the slot's page-CID against the region at INNER_OFFSET) that makes a raw slot read safe for an adopted page,
;; and every element type but INT32 (the slow arm would be the row). So this is the floor, not the cost of a safe door.
;;   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_vec_hand.vs 100000
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

;; the leaf holding index i of the vector at root r (the door's answer): the tail when i is past the trie, else the trie walk
(defn leaf-of [r i]
  (let [cnt (mmap/i32 (+ r 257)) tl (mmap/i32 (+ r 265))]
    (if (>= i (- cnt tl))
      (mmap/i32 (+ r 289))                                ;; the tail slot's INNER_OFFSET (273 + 16)
      (loop [node (mmap/i32 (+ r 353)) sh (mmap/i32 (+ r 261))]   ;; the trie slot's INNER_OFFSET (337 + 16)
        (if (> sh 0)
          (recur (mmap/i32 (+ node (+ 281 (* 64 (bit-and (bit-shift-right i sh) 31))))) (- sh 5))
          node)))))
;; element j (0..31) of leaf lf as a long: the INT32 block's payload
(defn elem [lf j] (let [e (mmap/i32 (+ lf (+ 281 (* 64 j))))] (if (= (mmap/i32 e) -791621423) (mmap/i32 (+ e 16)) (throw (ex-info "kind" {})))))

(defn nth-row [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn nth-hand [n v]
  (let [r (long (vs.core/rt-addr v)) cnt (mmap/i32 (+ r 257)) tstart (- cnt (mmap/i32 (+ r 265)))]
    (loop [i 0 acc 0 lb -1 lf 0]
      (if (< i n)
        (let [j (rem i 1000)
              b (if (< j tstart) (bit-shift-right j 5) -2)   ;; the leaf's number (-2: the tail)
              lf2 (if (= b lb) lf (leaf-of r j))
              off (if (= b -2) (- j tstart) (bit-and j 31))]
          (recur (inc i) (+ acc (elem lf2 off)) b lf2))
        acc))))
(defn reduce-row [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))
(defn reduce-hand [n v]
  (let [r (long (vs.core/rt-addr v)) cnt (mmap/i32 (+ r 257)) tstart (- cnt (mmap/i32 (+ r 265)))]
    (loop [k 0 acc 0]
      (if (< k (quot n 1000))
        (recur (inc k)
               (loop [j 0 a acc lf 0]
                 (if (< j cnt)
                   (let [lf2 (if (= 0 (bit-and j 31)) (leaf-of r j) (if (= j tstart) (leaf-of r j) lf))
                         off (if (>= j tstart) (- j tstart) (bit-and j 31))]
                     (recur (inc j) (+ a (elem lf2 off)) lf2))
                   a)))
        acc))))

(let [n (parse-long (first *command-line-args*))
      v (vec (range 1000))]
  (row "vec-nth-row" n #(nth-row n v))
  (row "vec-nth-hand" n #(nth-hand n v))
  (row "vec-reduce-row" n #(reduce-row n v))
  (row "vec-reduce-hand" n #(reduce-hand n v))
  (println "DONE"))
