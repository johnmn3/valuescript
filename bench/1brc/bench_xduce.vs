;; 1BRC benchmark — transducer version
;; Usage: vs bench/1brc/bench_xduce.vs -- <file> <nworkers>
;;
;; Line scanning produces a chunked lazy seq of [name temp] pairs.
;; Each worker chunk is processed via transduce with an identity xform
;; and an accumulating reducer into a transient map {name → Int32Array}.
;; Merge and format phases use transducers via into/transduce.

;; --- Byte-level line parser (returns chunked lazy seq) ---

(defn parse-temp [buf p end]
  (let [neg (= (aget buf p) 0x2D)
        p (if neg (inc p) p)
        d1 (- (aget buf p) 0x30)
        p2 (inc p)
        twodig (not= (aget buf p2) 0x2E)
        val (if twodig
              (+ (* d1 100) (* (- (aget buf p2) 0x30) 10)
                 (- (aget buf (+ p2 2)) 0x30))
              (+ (* d1 10) (- (aget buf (+ p2 1)) 0x30)))
        temp (if neg (- val) val)
        nl (loop [i (inc p)]
             (if (or (>= i end) (= (aget buf i) 10)) i (recur (inc i))))]
    [temp (inc nl)]))

(defn line-seq* [buf pos end]
  (lazy-seq
    (when (< pos end)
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
  (let [pos (if (> start 0)
              (loop [i start]
                (if (or (>= i end) (= (aget buf i) 10)) (inc i) (recur (inc i))))
              start)]
    (line-seq* buf pos end)))

;; --- Stats layout: Int32Array [mn, sum, mx, cnt] ---
(def MN 0) (def SM 1) (def MX 2) (def CNT 3)

(defn make-stats [temp]
  (let [s (int-array 4)]
    (aset s MN temp) (aset s SM temp) (aset s MX temp) (aset s CNT 1) s))

;; --- Accumulator: reducing function for [name temp] pairs ---

(defn accumulate [acc pair]
  (let [name (first pair)
        temp (second pair)]
    (if-let [s (get acc name)]
      (do (when (< temp (aget s MN)) (aset s MN temp))
          (aset s SM (+ (aget s SM) temp))
          (when (> temp (aget s MX)) (aset s MX temp))
          (aset s CNT (inc (aget s CNT)))
          acc)
      (assoc! acc name (make-stats temp)))))

;; --- Process chunk: transduce with identity xform ---
;; The xform slot is (map identity) here — a no-op pass-through.
;; Composable: swap in (comp (filter valid?) (map transform)) to
;; add filtering/transformation without changing the reducer.

(defn process-chunk [buf start end]
  (persistent!
    (transduce (map identity) accumulate (transient {}) (line-seq buf start end))))

;; --- Merge: transduce over seq of result maps ---

(defn merge-entry [acc entry]
  (let [name (first entry)
        stats (second entry)]
    (if-let [existing (get acc name)]
      (do (when (< (aget stats MN) (aget existing MN)) (aset existing MN (aget stats MN)))
          (aset existing SM (+ (aget existing SM) (aget stats SM)))
          (when (> (aget stats MX) (aget existing MX)) (aset existing MX (aget stats MX)))
          (aset existing CNT (+ (aget existing CNT) (aget stats CNT)))
          acc)
      (assoc! acc name (let [s (int-array 4)]
                          (aset s MN (aget stats MN))
                          (aset s SM (aget stats SM))
                          (aset s MX (aget stats MX))
                          (aset s CNT (aget stats CNT))
                          s)))))

;; --- Format: transducer from [name stats] → string ---

(def format-xf
  (map (fn [[name s]]
         (str name "="
              (.toFixed (/ (aget s MN) 10.0) 1) "/"
              (.toFixed (/ (Math/round (double (/ (* (aget s SM) 10) (aget s CNT)))) 100.0) 1) "/"
              (.toFixed (/ (aget s MX) 10.0) 1)))))

;; --- Main ---

(def args (filter #(not= "--" %) *command-line-args*))
(def file (or (first args) "/tmp/1brc_1m.txt"))
(def nworkers (or (js/parseInt (second args)) 2))

(def buf (file-bytes file))
(def len (alength buf))
(def chunk-size (long (Math/ceil (double (/ len nworkers)))))

;; Launch worker futures
(def futures (make-array 0))
(dotimes [i nworkers]
  (let [s (* i chunk-size)
        e (min (* (inc i) chunk-size) len)]
    (when (< s len)
      (let [fpath file start s end-pos e]
        (.push futures (thread-future (fn [] (process-chunk (file-bytes fpath) start end-pos))))))))

;; Collect and merge via transduce — flatten all result maps into one
(def merged
  (if (= (alength futures) 1)
    @(aget futures 0)
    (persistent!
      (reduce (fn [acc i]
                (let [result @(aget futures i)]
                  (if result
                    (transduce (mapcat seq) merge-entry acc result)
                    acc)))
              (transient {})
              (range nworkers)))))

;; Format via into + transducer, sort, print
(let [entries (sort (into [] format-xf merged))]
  (println (str "{" (apply str (interpose ", " entries)) "}")))
