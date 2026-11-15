;; bench_sharded.vs — sharded variant of bench_parallel_wasm.vs.
;; IDENTICAL chunk/worker/merge logic; the driver differs: the stock program
;; slurps ONE file into a slab string (2 GiB slab cap => a ~13.7 GB billion-row
;; input cannot be held). This variant takes N segment files + a worker count,
;; runs the same machinery per segment, and folds each segment's merged table
;; into one accumulated table (integer tenths => the fold is exact). Peak slab
;; residency is one segment. Args: <seg1> [seg2 ...] <nworkers>.
;; Pure VS (no js/ interop): file read via slurp, byte access via int-array,
;; VS vectors/maps for tables, vs.thread/thread-future + thread-join for
;; parallelism (qualified, so the mesh transform rewires them).
;;
;; Workers return [lstart p min sum max count] — numbers only — because
;; strings/keywords do not survive the worker->main trip yet (they read back
;; as nil). Main decodes station names from its own buffer via the offsets.
;; The file is read once by main; the buffer is captured in the future
;; closures (shared slab), not re-read per worker.
;;
;; Serial:   wasmtime run -W exceptions=y -W shared-memory=y bench_parallel_wasm.wasm <file> <nworkers>
;;           (thread-future runs inline)
;; Parallel: transform with vs/wasm-threads/transform.py, then run under a
;;           mesh host (term/hosts/wasmtime/vs-mesh or wasm-threads/mesh.mjs) with --workers 4 -- or
;;           `vs mesh bench_parallel_wasm.vs --workers 4 -- <file> 4` in one step.
(ns brc-wasm
  (:require [vs.thread :refer [thread-future thread-join thread-worker-loop]]))

;; Keep thread-worker-loop referenced so it survives into the compiled
;; output; vs/wasm-threads/transform.py rewires it to vs_worker_loop.
(def _worker-loop-keep thread-worker-loop)
;; Keep the vs.core prog-h-* mesh helpers referenced so they survive
;; tree-shaking; vs/wasm-threads/transform.py rewires them to the appended
;; WAT thread primitives (fatal on missing).
(def _mesh-keep
  [vs.core/prog-h-mesh-active?
   vs.core/prog-h-mesh-init-active?
   vs.core/prog-h-mesh-spawn
   vs.core/prog-h-vfuture-slot-poll
   vs.core/prog-h-vfuture-slot-await
   vs.core/prog-h-vfuture-slot-claim
   vs.core/prog-h-vfuture-slot-resolve
   vs.core/prog-h-vfuture-slot-cancel
   vs.core/prog-h-signal-new])

(def TABLE-SIZE 4096)
(def TABLE-MASK 4095)
;; slot: [hash min max count nlen lstart p]
(def SLOT-HASH 0) (def SLOT-MIN 1) (def SLOT-MAX 2)
(def SLOT-COUNT 3) (def SLOT-NLEN 4)
(def SLOT-LSTART 5) (def SLOT-P 6)

(defn file-bytes [path]
  (let [s (slurp path)
        n (count s)
        buf (int-array n)]
    (dotimes [i n]
      (aset buf i (bit-and (.charCodeAt s i) 255)))
    buf))

(defn make-slot []
  (let [s (make-array 7)]
    (aset s 0 0) (aset s 1 999999) (aset s 2 -999999)
    (aset s 3 0) (aset s 4 0) (aset s 5 0) (aset s 6 0)
    s))

(defn make-table []
  (let [t (make-array TABLE-SIZE)]
    (dotimes [i TABLE-SIZE]
      (aset t i (make-slot)))
    t))

(defn byte-at [b i] (bit-and (.charCodeAt b i) 255))

(defn process-chunk [b start end]
  (let [table (make-table)
        sums (int-array TABLE-SIZE)]
    ;; a chunk past the first starts at the line after the newline at or after start - 1: the line that begins
    ;; exactly at start is this chunk's (the chunk before stops at pos >= end). From start it was nobody's: MEASURED,
    ;; "a;1.0\nb;2.0\n" in 2 chunks (the second starts at b) printed stations=1.
    (let [pos (if (> start 0)
                (loop [i (dec start)]
                  (if (or (>= i end) (= (byte-at b i) 10))
                    (inc i)
                    (recur (inc i))))
                start)]
      (loop [pos pos]
        (when (< pos end)
          (let [lstart pos
                result (loop [p pos
                              h 0x811c9dc5]
                         (if (= (byte-at b p) 0x3B)
                           (let [namelen (- p lstart)
                                 hash h
                                 tp (inc p)
                                 neg (= (byte-at b tp) 0x2D)
                                 tp (if neg (inc tp) tp)
                                 d1 (- (byte-at b tp) 0x30)
                                 tp (inc tp)
                                 twodig (not= (byte-at b tp) 0x2E)
                                 val (if twodig
                                       (+ (* d1 100)
                                          (* (- (byte-at b tp) 0x30) 10)
                                          (- (byte-at b (+ tp 2)) 0x30))
                                       (+ (* d1 10)
                                          (- (byte-at b (+ tp 1)) 0x30)))
                                 temp (if neg (- val) val)
                                 ;; the newline's position is arithmetic, not a rescan: the temp
                                 ;; field's shape is fixed ([-]d.d or [-]dd.d), so from the first
                                 ;; temp char it sits at tp+3 (two digits) or tp+2 (one digit).
                                 ;; MEASURED (perf-1brc, 2026-10-18): the old rescan loop cost
                                 ;; ~14% of serial wall and ~11% of 4-worker wall at 500k rows.
                                 nl (+ tp (if twodig 3 2))
                                 idx (bit-and hash TABLE-MASK)]
                             (loop [idx idx]
                               (let [slot (aget table idx)]
                                 (cond
                                   (zero? (aget slot SLOT-COUNT))
                                   (do
                                     (aset slot SLOT-HASH hash)
                                     (aset slot SLOT-MIN temp)
                                     (aset slot SLOT-MAX temp)
                                     (aset slot SLOT-COUNT 1)
                                     (aset slot SLOT-NLEN namelen)
                                     (aset slot SLOT-LSTART lstart)
                                     (aset slot SLOT-P p)
                                     (aset sums idx temp))
                                   (and (= (aget slot SLOT-HASH) hash)
                                        (= (aget slot SLOT-NLEN) namelen))
                                   (do
                                     (when (< temp (aget slot SLOT-MIN))
                                       (aset slot SLOT-MIN temp))
                                     (when (> temp (aget slot SLOT-MAX))
                                       (aset slot SLOT-MAX temp))
                                     (aset sums idx (+ (aget sums idx) temp))
                                     (aset slot SLOT-COUNT
                                           (inc (aget slot SLOT-COUNT))))
                                   :else (recur (bit-and (inc idx) TABLE-MASK)))))
                             (inc nl))
                           (recur (inc p)
                                  (bit-and (* (bit-xor h (byte-at b p))
                                              0x01000193) 0xFFFFFFFF))))]
            (recur result)))))
    ;; numbers-only return: [lstart p min sum max count]
    (loop [i 0
           out []]
      (if (>= i TABLE-SIZE)
        out
        (let [slot (aget table i)]
          (recur (inc i)
                 (if (> (aget slot SLOT-COUNT) 0)
                   (conj out
                         [(aget slot SLOT-LSTART)
                          (aget slot SLOT-P)
                          (aget slot SLOT-MIN)
                          (aget sums i)
                          (aget slot SLOT-MAX)
                          (aget slot SLOT-COUNT)])
                   out)))))))

;; The name's bytes, [lstart, pend) -- BYTE offsets, the domain `.charCodeAt` (byte-at) works in, so the slice is
;; `.substring` (byte-domain too: program-runtime sub2). NOT `.charAt` per byte: a program's `.charAt` lowers to core
;; `nth`, which indexes a string by CODE POINT, walking from byte 0 to find index i (rt-str-char-at): O(i) per call,
;; and a byte offset is a code-point index only for ASCII input. MEASURED (L05 C17, 2026-10-13): at 500k rows the
;; per-char spelling cost main 26,883 ms of merge with 2 chunks and 53 ms with 1 (the second chunk's names sit past
;; byte 3.4M: 2,000 `.charAt`s at index 3,400,000 take 16,329 ms, at index 100 13 ms), which made 2 and 4 workers
;; slower than serial while the workers' own phase scaled.
(defn bytes->str [b lstart pend]
  (.substring b lstart pend))

(defn fmt-tenths [v]
  (let [neg (neg? v)
        a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a)
        a (if neg (- a) a)
        q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

;; Parse args: segment files..., then the worker count.
(def args (filter #(not= "--" %) *command-line-args*))
(def seg-files (vec (butlast args)))
(def nworkers (or (parse-long (last args)) 2))

(defn process-buffer
  "The stock chunk/future/merge machinery over one segment buffer.
   Returns the per-segment merged map name -> [min sum max count]."
  [b]
  (let [len (count b)
        chunk-size (quot (+ len (dec nworkers)) nworkers)
        futures
        (loop [i 0 futs []]
          (if (>= i nworkers)
            futs
            (let [s (* i chunk-size)
                  e (if (< (* (inc i) chunk-size) len) (* (inc i) chunk-size) len)]
              (recur (inc i)
                     (if (< s len)
                       (conj futs (thread-future (fn [] (process-chunk b s e))))
                       futs)))))]
    (reduce (fn [m fut]
              (reduce (fn [m entry]
                        (let [name (bytes->str b (nth entry 0) (nth entry 1))
                              mn (nth entry 2) sm (nth entry 3)
                              mx (nth entry 4) cnt (nth entry 5)]
                          (if-let [s (get m name)]
                            (assoc m name [(if (< mn (nth s 0)) mn (nth s 0))
                                           (+ (nth s 1) sm)
                                           (if (> mx (nth s 2)) mx (nth s 2))
                                           (+ (nth s 3) cnt)])
                            (assoc m name [mn sm mx cnt]))))
                      m (thread-join fut)))
            {} futures)))

;; Fold the segments into one accumulated table (integer tenths: exact).
(def merged
  (reduce (fn [acc seg]
            (reduce (fn [m [name v]]
                      (if-let [s (get m name)]
                        (assoc m name [(if (< (nth v 0) (nth s 0)) (nth v 0) (nth s 0))
                                       (+ (nth s 1) (nth v 1))
                                       (if (> (nth v 2) (nth s 2)) (nth v 2) (nth s 2))
                                       (+ (nth s 3) (nth v 3))])
                        (assoc m name v)))
                    acc (process-buffer (slurp seg))))
          {} seg-files))

;; Format
(def entries
  (reduce (fn [v [name s]]
            (conj v (str name "="
                         (fmt-tenths (nth s 0)) "/"
                         (fmt-tenths (round-div (nth s 1) (nth s 3))) "/"
                         (fmt-tenths (nth s 2)))))
          [] merged))
(println (str "{" (clojure.string/join ", " (sort entries)) "}"))
(println (str "stations=" (count merged)))
