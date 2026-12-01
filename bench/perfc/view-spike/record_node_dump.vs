;; U4 step 1: a defrecord instance's bitmap node — where its fields' bytes lie (hamt.vs's layout: root tag @256, count
;; @257, root child slot @261 (64 B, the child's address @+16); node tag @256, kv_total u16 @259, data_bm @261, node_bm
;; @265, children cc x 64 @269, hashes dc x 16, then the kv region: per entry [klen i32][kbytes][vlen i32][vbytes])
(defrecord R [a b])
(defrecord Q [name n x])
(defn popc [x] (loop [x (bit-and x 0xFFFFFFFF) c 0] (if (= x 0) c (recur (bit-shift-right x 1) (+ c (bit-and x 1))))))
(defn bytes-at [a n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (mmap/u8 (+ a i)))) v)))
(defn dump [nm r]
  (let [root (long (vs.core/rt-addr r))
        node (mmap/i32 (+ root 277))
        dbm (mmap/i32 (+ node 261)) nbm (mmap/i32 (+ node 265))
        dc (popc dbm) cc (popc nbm)
        kvt (+ (mmap/u8 (+ node 259)) (* 256 (mmap/u8 (+ node 260))))
        kv0 (+ node 269 (* 64 cc) (* 16 dc))]
    (println nm "root" root "tag" (mmap/u8 (+ root 256)) "count" (mmap/i32 (+ root 257)) "node" node "ntag" (mmap/u8 (+ node 256))
             "data_bm" dbm "node_bm" nbm "dc" dc "cc" cc "kv_total" kvt "kv@" (- kv0 node))
    (loop [p kv0 i 0]
      (when (< i dc)
        (let [kl (mmap/i32 p) kb (bytes-at (+ p 4) kl) vl (mmap/i32 (+ p 4 kl)) vb (bytes-at (+ p 8 kl) (min vl 40))]
          (println "   entry" i "@" (- p node) "klen" kl "key" (apply str (map char (rest kb))) (first kb) "vlen" vl "val" vb)
          (recur (+ p 8 kl vl) (inc i)))))))
(dump "R(5,2)" (R. 5 2))
(dump "R(70000,2)" (R. 70000 2))
(dump "R(2.5,nil)" (R. 2.5 nil))
(dump "Q" (Q. "abc" 7 [1 2]))
(dump "{:a 5 :b 2}" {:a 5 :b 2})
