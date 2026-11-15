;; 1BRC — slab-native, no heap arrays
;; Uses deftype + typed-array for the hash table, Eve typed arrays for sums

(def TABLE-SIZE 4096)
(def TABLE-MASK 4095)

(deftype Slot [^:int32 ^:mutable hash
               ^:int32 ^:mutable mn
               ^:int32 ^:mutable mx
               ^:int32 ^:mutable count
               ^:int32 ^:mutable nlen])

(defn process-chunk [buf start end]
  (let [table (typed-array Slot TABLE-SIZE)
        ;; Sums stored as a flat int32 typed-array in the slab
        sums (int-array TABLE-SIZE)
        ;; Names: one slot per table index (was a js/Map keyed by index: L15 C3 refuses js/ construction)
        names (make-array TABLE-SIZE)]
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
                      ;; Probe hash table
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
    ;; Return slab-resident results: vector of vectors
    ;; Each entry is [name min sum max count] — all slab values
    (loop [i 0 out []]
      (if (>= i TABLE-SIZE)
        out
        (let [slot (typed-array-nth table i)]
          (if (> (.-count slot) 0)
            (recur (inc i) (conj out [(aget names i) (.-mn slot) (aget sums i) (.-mx slot) (.-count slot)]))
            (recur (inc i) out)))))))

;; --- Main ---
(def file (or (first (filter #(not= "--" %) *command-line-args*)) "/tmp/1brc_1m.txt"))
(def buf (file-bytes file))
(def len (alength buf))

(let [result (process-chunk buf 0 len)]
  ;; Format — collect into a JS array for sorting, then join
  ;; (JS sort is needed for locale-correct string ordering)
  (let [arr (make-array 0)]
    (doseq [entry result]
      (let [name (nth entry 0) mn (nth entry 1) sm (nth entry 2)
            mx (nth entry 3) cnt (nth entry 4)]
        (.push arr
          (str name "="
               (.toFixed (/ mn 10.0) 1) "/"
               (.toFixed (/ (Math/round (double (/ (* sm 10) cnt))) 100.0) 1) "/"
               (.toFixed (/ mx 10.0) 1)))))
    (.sort arr)
    (println (str "{" (.join arr ", ") "}"))))
