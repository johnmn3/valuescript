;; 1BRC parallel benchmark — v2: deftype Slot on main thread, workers resolve from slab
;; Usage: vs bench/1brc/bench_parallel_v2.vs -- <file> <nworkers>

(def TABLE-SIZE 4096)
(def TABLE-MASK 4095)

;; Top-level deftype — stored in slab, workers hydrate from :types
(deftype Slot [^:int32 ^:mutable hash
               ^:int32 ^:mutable mn
               ^:int32 ^:mutable mx
               ^:int32 ^:mutable count
               ^:int32 ^:mutable nlen])

(defn process-chunk [buf start end]
  (let [table (typed-array Slot TABLE-SIZE)
        sums (int-array TABLE-SIZE)
        names (make-array TABLE-SIZE)]
    (let [pos (if (> start 0)
                (loop [i start]
                  (if (or (>= i end) (= (aget buf i) 10)) (inc i) (recur (inc i))))
                start)]
      (loop [pos pos]
        (when (< pos end)
          (let [lstart pos
                result
                (loop [p pos h (int 0x811c9dc5)]
                  (if (= (aget buf p) 0x3B)
                    (let [namelen (- p lstart)
                          hash (bit-or h 0)
                          tp (inc p)
                          neg (= (aget buf tp) 0x2D)
                          tp (if neg (inc tp) tp)
                          d1 (- (aget buf tp) 0x30)
                          tp (inc tp)
                          twodig (not= (aget buf tp) 0x2E)
                          val (if twodig
                                (+ (* d1 100) (* (- (aget buf tp) 0x30) 10)
                                   (- (aget buf (+ tp 2)) 0x30))
                                (+ (* d1 10) (- (aget buf (+ tp 1)) 0x30)))
                          temp (if neg (- val) val)
                          nl (loop [i (inc p)]
                               (if (or (>= i end) (= (aget buf i) 10)) i (recur (inc i))))
                          idx (bit-and (unsigned-bit-shift-right hash 0) TABLE-MASK)]
                      (loop [idx idx]
                        (let [slot (typed-array-nth table idx)]
                          (cond
                            (zero? (.-count slot))
                            (do (set! (.-hash slot) hash)
                                (set! (.-mn slot) temp)
                                (set! (.-mx slot) temp)
                                (set! (.-count slot) 1)
                                (set! (.-nlen slot) namelen)
                                (aset names idx (.toString buf "utf8" lstart p))
                                (aset sums idx temp))
                            (and (= (.-hash slot) hash) (= (.-nlen slot) namelen))
                            (do (when (< temp (.-mn slot)) (set! (.-mn slot) temp))
                                (when (> temp (.-mx slot)) (set! (.-mx slot) temp))
                                (aset sums idx (+ (aget sums idx) temp))
                                (set! (.-count slot) (inc (.-count slot))))
                            :else
                            (recur (bit-and (inc idx) TABLE-MASK)))))
                      (inc nl))
                    (recur (inc p)
                           (unsigned-bit-shift-right
                             (* (bit-xor h (aget buf p)) 0x01000193) 0))))]
            (recur result)))))
    ;; Results as JS arrays for cross-thread serialization
    (let [out (make-array 0)]
      (dotimes [i TABLE-SIZE]
        (let [slot (typed-array-nth table i)]
          (when (> (.-count slot) 0)
            (.push out (let [e (make-array 5)] (aset e 0 (aget names i)) (aset e 1 (.-mn slot)) (aset e 2 (aget sums i)) (aset e 3 (.-mx slot)) (aset e 4 (.-count slot)) e)))))
      out)))

;; Parse args
(def args (filter #(not= "--" %) *command-line-args*))
(def file (or (first args) "/tmp/1brc_1m.txt"))
(def nworkers (or (js/parseInt (second args)) 2))

(def buf (file-bytes file))
(def len (alength buf))
(def chunk-size (long (Math/ceil (double (/ len nworkers)))))

;; Launch futures
(def futures (make-array 0))
(dotimes [i nworkers]
  (let [s (* i chunk-size)
        e (min (* (inc i) chunk-size) len)]
    (when (< s len)
      (let [fpath file start s end-pos e]
        (.push futures (thread-future (fn [] (process-chunk (file-bytes fpath) start end-pos))))))))

;; Merge
(def merged (atom {}))   ;; a map of station -> its 4-slot array (was (js/Map.): L15 C3 refuses js/ construction)
(dotimes [i (alength futures)]
  (let [result @(aget futures i)]
    (when result
      (dotimes [j (alength result)]
        (let [entry (aget result j)
              name (aget entry 0) mn (aget entry 1) sm (aget entry 2) mx (aget entry 3) cnt (aget entry 4)]
          (if-let [s (get @merged name)]
            (do (when (< mn (aget s 0)) (aset s 0 mn))
                (aset s 1 (+ (aget s 1) sm))
                (when (> mx (aget s 2)) (aset s 2 mx))
                (aset s 3 (+ (aget s 3) cnt)))
            (swap! merged assoc name (let [a (int-array 4)] (aset a 0 mn) (aset a 1 sm) (aset a 2 mx) (aset a 3 cnt) a))))))))

;; Format
(def entries (make-array 0))
(doseq [[name s] (sort-by key @merged)]
  (.push entries
    (str name "="
         (.toFixed (/ (aget s 0) 10.0) 1) "/"
         (.toFixed (/ (Math/round (double (/ (* (aget s 1) 10) (aget s 3)))) 100.0) 1) "/"
         (.toFixed (/ (aget s 2) 10.0) 1))))
(.sort entries)
(println (str "{" (.join entries ", ") "}"))
