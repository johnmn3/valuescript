;; 1BRC — parallel via thread-future, JS arrays for hash table

(def TABLE-SIZE 4096)
(def TABLE-MASK 4095)
;; Per-slot: [hash, min, max, count, nameLen, name]
;; Using JS arrays since deftype doesn't transfer to workers yet
(def SLOT-HASH 0)
(def SLOT-MIN 1)
(def SLOT-MAX 2)
(def SLOT-COUNT 3)
(def SLOT-NLEN 4)
(def SLOT-NAME 5)
(def SLOT-SIZE 6)

(defn make-table []
  (let [t (make-array TABLE-SIZE)]
    (dotimes [i TABLE-SIZE] (aset t i (make-array 0 999999 -999999 0 0 nil)))
    t))

(defn process-chunk [buf start end]
  (let [table (make-table)
        sums (make-array TABLE-SIZE)]
    ;; Adjust start to newline boundary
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
                      ;; Probe
                      (loop [idx idx]
                        (let [slot (aget table idx)]
                          (cond
                            (zero? (aget slot SLOT-COUNT))
                            (do (aset slot SLOT-HASH hash)
                                (aset slot SLOT-MIN temp)
                                (aset slot SLOT-MAX temp)
                                (aset slot SLOT-COUNT 1)
                                (aset slot SLOT-NLEN namelen)
                                (aset slot SLOT-NAME (.toString buf "utf8" lstart p))
                                (aset sums idx temp))
                            (and (= (aget slot SLOT-HASH) hash) (= (aget slot SLOT-NLEN) namelen))
                            (do (when (< temp (aget slot SLOT-MIN)) (aset slot SLOT-MIN temp))
                                (when (> temp (aget slot SLOT-MAX)) (aset slot SLOT-MAX temp))
                                (aset sums idx (+ (aget sums idx) temp))
                                (aset slot SLOT-COUNT (inc (aget slot SLOT-COUNT))))
                            :else
                            (recur (bit-and (inc idx) TABLE-MASK)))))
                      (inc nl))
                    (recur (inc p)
                           (unsigned-bit-shift-right
                             (* (bit-xor h (aget buf p)) 0x01000193) 0))))]
            (recur result)))))
    ;; Return results
    (let [out (make-array 0)]
      (dotimes [i TABLE-SIZE]
        (let [slot (aget table i)]
          (when (> (aget slot SLOT-COUNT) 0)
            (.push out (make-array (aget slot SLOT-NAME) (aget slot SLOT-MIN) (aget sums i) (aget slot SLOT-MAX) (aget slot SLOT-COUNT)))))

      out)))

;; --- Main ---
(def file (or (first (remove #(= "--" %) *command-line-args*)) "/dev/stdin"))
(def buf (file-bytes file))
(def len (alength buf))
(def ncpu (available-processors))
(def chunk-size (long (Math/ceil (double (/ len ncpu)))))

;; Launch futures — each worker reads the file independently
(def futures (make-array 0))
(dotimes [i ncpu]
  (let [s (* i chunk-size)
        e (min (* (inc i) chunk-size) len)]
    (when (< s len)
      ;; Capture file path and range as simple values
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
            (swap! merged assoc name (make-array mn sm mx cnt))))))))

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
