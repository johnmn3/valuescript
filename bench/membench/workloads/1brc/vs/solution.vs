;; 1BRC — flat hash table via deftype + typed-array

(deftype StationStats [^:int32 hash
                       ^:int32 mn
                       ^:int32 mx
                       ^:int32 count
                       ^:int32 nlen])

(def TABLE-SIZE 4096)
(def TABLE-MASK 4095)
(def table (typed-array StationStats TABLE-SIZE))
(def sums (int-array TABLE-SIZE))
(def names (make-array TABLE-SIZE))

(defn probe [idx hash namelen temp lstart p buf]
  (loop [idx idx]
    (let [slot (typed-array-nth table idx)]
      (cond
        (zero? (.-count slot))
        (do (set! (.-hash slot) hash)
            (set! (.-mn slot) temp)
            (set! (.-mx slot) temp)
            (set! (.-count slot) 1)
            (set! (.-nlen slot) namelen)
            (aset sums idx temp)
            (aset names idx (.toString buf "utf8" lstart p)))
        (and (= (.-hash slot) hash) (= (.-nlen slot) namelen))
        (do (when (< temp (.-mn slot)) (set! (.-mn slot) temp))
            (when (> temp (.-mx slot)) (set! (.-mx slot) temp))
            (aset sums idx (+ (aget sums idx) temp))
            (set! (.-count slot) (inc (.-count slot))))
        :else
        (recur (bit-and (inc idx) TABLE-MASK))))))

(def file (or (first (remove #(= "--" %) *command-line-args*)) "/dev/stdin"))
(def buf (file-bytes file))
(def len (alength buf))

;; Process all lines
(loop [pos 0]
  (when (< pos len)
    (let [lstart pos
          next-pos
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
                         (if (or (>= i len) (= (aget buf i) 10)) i (recur (inc i))))
                    idx (bit-and (unsigned-bit-shift-right hash 0) TABLE-MASK)]
                (probe idx hash namelen temp lstart p buf)
                (inc nl))
              (recur (inc p)
                     (unsigned-bit-shift-right
                       (* (bit-xor h (aget buf p)) 0x01000193) 0))))]
      (recur next-pos))))

;; Collect + sort + output (all at top level, no defn async issues)
(def results (make-array 0))
(dotimes [i TABLE-SIZE]
  (let [slot (typed-array-nth table i)]
    (when (> (.-count slot) 0)
      (let [n   (aget names i)
            mn  (/ (.-mn slot) 10.0)
            mx  (/ (.-mx slot) 10.0)
            cnt (.-count slot)
            sm  (aget sums i)
            mean (/ (Math/round (double (/ (* sm 10) cnt))) 100.0)]
        (.push results (str n "=" (.toFixed mn 1) "/" (.toFixed mean 1) "/" (.toFixed mx 1)))))))

(.sort results)
(println (str "{" (.join results ", ") "}"))
