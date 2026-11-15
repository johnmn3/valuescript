;;; 1BRC — vanilla Clojure style, auto-transducified via auto-ns.
;;;
;;; Written as plain idiomatic code: ->> pipelines, map, filter, reduce.
;;; auto-ns rewrites threading macros into fused transducers and
;;; parallelizes outermost loops automatically.
;;;
;;; Run:
;;;   node bench/1brc/generate.js --rows 50000 --output /tmp/xd_50k.txt
;;;   node bin/valuescript.js bench/1brc/auto_1brc.vs /tmp/xd_50k.txt

(auto-ns

;; --- Parsing ---

(defn parse-temp
  "Parse temperature from buffer starting at p (after semicolon).
   Returns [temp next-pos]."
  [buf p end]
  (let [neg (= (aget buf p) 0x2D)
        p (if neg (inc p) p)
        d1 (- (aget buf p) 0x30)
        p2 (inc p)
        twodig (not= (aget buf p2) 0x2E)
        val (if twodig
              (+ (* d1 100) (* (- (aget buf p2) 0x30) 10) (- (aget buf (+ p2 2)) 0x30))
              (+ (* d1 10) (- (aget buf (+ p2 1)) 0x30)))
        temp (if neg (- val) val)
        nl (loop [i (inc p)]
             (if (or (>= i end) (= (aget buf i) 10)) i (recur (inc i))))]
    [temp (inc nl)]))

(defn parse-lines
  "Parse buf[start..end) into a lazy seq of [name temp] pairs."
  [buf start end]
  (lazy-seq
    (when (< start end)
      (let [cb (chunk-buffer 32)]
        (loop [p start n 0]
          (if (and (< p end) (< n 32))
            (let [semi (loop [i p]
                         (if (= (aget buf i) 0x3B) i (recur (inc i))))
                  name (.toString buf "utf8" p semi)
                  [temp next-pos] (parse-temp buf (inc semi) end)]
              (chunk-append cb [name temp])
              (recur next-pos (inc n)))
            (chunk-cons (chunk cb) (parse-lines buf p end))))))))

;; --- Accumulation ---

(defn make-stats [temp]
  (let [s (int-array 4)]
    (aset s 0 temp)   ;; min
    (aset s 1 temp)   ;; sum
    (aset s 2 temp)   ;; max
    (aset s 3 1)      ;; count
    s))

(defn accumulate
  "Fold a [name temp] pair into the accumulator (transient map)."
  [acc pair]
  (let [name (first pair)
        temp (second pair)]
    (if-let [s (get acc name)]
      (do (when (< temp (aget s 0)) (aset s 0 temp))
          (aset s 1 (+ (aget s 1) temp))
          (when (> temp (aget s 2)) (aset s 2 temp))
          (aset s 3 (inc (aget s 3)))
          acc)
      (assoc! acc name (make-stats temp)))))

;; --- Formatting ---
;; Keep transducible steps contiguous so auto-ns fuses them.

(defn format-station [result name]
  (let [s (get result name)
        mn  (/ (aget s 0) 10.0)
        mx  (/ (aget s 2) 10.0)
        cnt (aget s 3)
        sm  (aget s 1)
        mean (/ (Math/round (double (/ (* sm 10) cnt))) 100.0)]
    (str name "=" (.toFixed mn 1) "/" (.toFixed mean 1) "/" (.toFixed mx 1))))

(defn format-output
  "Format the result map into the 1BRC output string."
  [result]
  (->> (keys result)
       (map #(format-station result %))
       (sort)
       (interpose ", ")
       (apply str)
       (#(str "{" % "}"))))

;; --- Main ---

(def args (filter #(not= "--" %) *command-line-args*))
(def file (or (first args) "/tmp/xd_50k.txt"))
(def buf (file-mmap file))
(def len (alength buf))

(def t0 (System/currentTimeMillis))

;; Core pipeline: parse → accumulate → format
;; The ->> through map is transducer-fusible; reduce terminates.
(def result
  (->> (parse-lines buf 0 len)
       (map identity)
       (reduce accumulate (transient {}))))

(def result (persistent! result))

(def t1 (System/currentTimeMillis))
(println (format-output result))
(println (str "ms=" (- t1 t0) " keys=" (count result)))

) ;; end auto-ns
