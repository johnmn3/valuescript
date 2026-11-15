;; Parallel xduce using thread-pmap (chunked).
(def MN 0) (def SM 1) (def MX 2) (def CNT 3)

(defn make-stats [t]
  (let [s (int-array 4)]
    (aset s MN t) (aset s SM t) (aset s MX t) (aset s CNT 1) s))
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
(defn process-chunk [chunk]
  (let [path (nth chunk 0) start (nth chunk 1) end (nth chunk 2)
        buf (file-bytes path) len (alength buf) e (min end len)
        result (persistent! (transduce (map identity) accumulate (transient {}) (line-seq buf start e)))]
    (apply str
      (interpose "\u0001"
        (map (fn [k]
          (let [s (get result k)]
            (str k "\u0002" (aget s MN) "\u0002" (aget s SM) "\u0002" (aget s MX) "\u0002" (aget s CNT))))
          (keys result))))))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (or (first args) "/tmp/1brc_1m.txt"))
(def nworkers (or (js/parseInt (second args)) 2))
(def len (file-size file))
(def cs (long (Math/ceil (double (/ len nworkers)))))
(println (str "file=" file " bytes=" len " workers=" nworkers))

;; Build N chunk specs and dispatch via chunked pmap
(def chunks (mapv (fn [i] [file (* i cs) (min (* (inc i) cs) len)]) (range nworkers)))

(def t0 (System/currentTimeMillis))
(def results @(thread-pmap process-chunk chunks))
(def proc-ms (- (System/currentTimeMillis) t0))

;; Merge string results
(def merged (atom {}))   ;; a map of station -> its 4-slot array (was (js/Map.): L15 C3 refuses js/ construction)
(doseq [r0 results]
  (let [r (str r0)]
    (when (and r (not= "" r))
      (let [recs (.split r "\u0001")]
        (dotimes [i (alength recs)]
          (let [fields (.split (aget recs i) "\u0002")
                name (aget fields 0)
                mn (js/parseInt (aget fields 1))
                sm (js/parseInt (aget fields 2))
                mx (js/parseInt (aget fields 3))
                cnt (js/parseInt (aget fields 4))]
            (if-let [m (get @merged name)]
              (do (when (< mn (aget m 0)) (aset m 0 mn))
                  (aset m 1 (+ (aget m 1) sm))
                  (when (> mx (aget m 2)) (aset m 2 mx))
                  (aset m 3 (+ (aget m 3) cnt)))
              (swap! merged assoc name (let [a (long-array 4)] (aset a 0 mn) (aset a 1 sm) (aset a 2 mx) (aset a 3 cnt) a)))))))))

(def total-ms (- (System/currentTimeMillis) t0))
(println (str "process-ms=" proc-ms " total-ms=" total-ms " keys=" (count @merged)))
