;; Canonical transducer 1BRC. Uses [name temp] vec literal per row.
;; No user-side tricks — relies on the language's small-vec fast path.
(def MN 0) (def SM 1) (def MX 2) (def CNT 3)
(defn make-stats [temp]
  (let [s (int-array 4)]
    (aset s MN temp) (aset s SM temp) (aset s MX temp) (aset s CNT 1) s))
(defn accumulate [acc pair]
  (let [name (first pair) temp (second pair)]
    (if-let [s (get acc name)]
      (do (when (< temp (aget s MN)) (aset s MN temp))
          (aset s SM (+ (aget s SM) temp))
          (when (> temp (aget s MX)) (aset s MX temp))
          (aset s CNT (inc (aget s CNT)))
          acc)
      (assoc! acc name (make-stats temp)))))
(defn parse-temp [buf p end]
  (let [neg (= (aget buf p) 0x2D) p (if neg (inc p) p)
        d1 (- (aget buf p) 0x30) p2 (inc p)
        twodig (not= (aget buf p2) 0x2E)
        val (if twodig (+ (* d1 100) (* (- (aget buf p2) 0x30) 10) (- (aget buf (+ p2 2)) 0x30))
                       (+ (* d1 10) (- (aget buf (+ p2 1)) 0x30)))
        temp (if neg (- val) val)
        nl (loop [i (inc p)] (if (or (>= i end) (= (aget buf i) 10)) i (recur (inc i))))]
    [temp (inc nl)]))
(defn line-seq* [buf pos end]
  (lazy-seq (when (< pos end)
    (let [cb (chunk-buffer 32)]
      (loop [p pos n 0]
        (if (and (< p end) (< n 32))
          (let [semi (loop [i p] (if (= (aget buf i) 0x3B) i (recur (inc i))))
                name (.toString buf "utf8" p semi)
                [temp next-pos] (parse-temp buf (inc semi) end)]
            (chunk-append cb [name temp])
            (recur next-pos (inc n)))
          (chunk-cons (chunk cb) (line-seq* buf p end))))))))
(defn line-seq [buf start end]
  (let [pos (if (> start 0) (loop [i start] (if (or (>= i end) (= (aget buf i) 10)) (inc i) (recur (inc i)))) start)]
    (line-seq* buf pos end)))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (or (first args) "/tmp/xd_50k.txt"))
(def buf (file-mmap file))
(def len (alength buf))
(def t0 (System/currentTimeMillis))
(def result (persistent! (transduce (map identity) accumulate (transient {}) (line-seq buf 0 len))))
(println (str "ms=" (- (System/currentTimeMillis) t0) " keys=" (count result)))
