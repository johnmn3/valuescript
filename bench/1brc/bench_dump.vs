;; bench_dump.vs — dump variant of bench_sharded.vs: same machinery,
;; machine-readable per-station output for the process-per-slice orchestrator.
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

;; THE HOT LOOP (perf-1brc-revive F2, 2026-10-24): ONE loop over the input's bytes IN PLACE through the emitter's memory
;; arms -- (mmap/u8 (+ b p)) at b = the slurped string's leaf bytes (vs.core/rt-addr + string.vs STRING_BYTES_OFF 24) --
;; with the slot table in an (mmap/reserve!) window, every local a rung long (jit_wasm.vs THE UNBOXED RUNG). Three modes:
;; lstart < 0 = skipping to the first newline (a chunk past the first starts at the line after the newline at or after
;; start-1, exactly as before); idx >= 0 = probing the slot table for the row just parsed (temp, namelen, nl carried);
;; else scanning the name (h = FNV-1a so far). A slot is 32 B: hash i32 (compared unsigned: the i32 arm reads back
;; signed), min, max, count, namelen, lstart (i32 each), sum i64 at +24.
;; Written to what the rung accepts today, MEASURED by the probe series p0-p27 and v0-v10
;; (perf-1brc-revive-data/probe-rung-*.txt): no boolean / nil / HOST let binding in the frame (one slot-reuse collision
;; leaves the whole frame unguarded and the BOXED body runs: w5-guard-install); no nested loop whose value feeds a local;
;; no let-bound ADDRESS feeding an arm (G9b / G10a demote): addresses are spelled inline; the base and the window arrive as
;; parameters and are carried as loop locals (a parameter read only as an arm's address is not guarded: p14 / p15); a
;; STORE's value is a long local or a literal (w5-mmap-store?), else the store is a by-name call whose arguments are held
;; and boxed -- on a worker (adopted pages) 34 allocator events a row and 2.6x the time (v4-v9), so the two increments
;; are let-bound first (v10). MEASURED (v10): 500k rows scanned in 39 ms serial / 44 ms on a worker, 83,806 allocator
;; events in the whole run, against 10.7 s and 56.5 million events for the boxed loop it replaces; output identical.
(defn scan-rows [b0 start end w0]
  ;; no `let` in the frame: the emitter holds a let whose value is an `if` or a memory-arm read (not a known scalar), in
  ;; the rung body too, and on a worker (adopted pages) each hold allocates and frees an entry — MEASURED 16 hold sites,
  ;; 34 allocator events a row, 2.6x the time of main's run of the same bytes (perf-1brc-revive v4-v6)
  (loop [lstart (if (> start 0) -1 start)
         p (if (> start 0) (dec start) start)
         h 0x811c9dc5
         rows 0
         b b0
         w w0
         idx -1
         temp 0
         namelen 0
         nl 0]
    (cond
      (< lstart 0)
      (if (>= p end)
        rows
        (if (= (mmap/u8 (+ b p)) 10)
          (recur (inc p) (inc p) h rows b w -1 0 0 0)
          (recur -1 (inc p) h rows b w -1 0 0 0)))
      (>= idx 0)
      (if (= (mmap/i32 (+ (+ w (* 32 idx)) 12)) 0)
        (do
          (mmap/i32! (+ w (* 32 idx)) h)
          (mmap/i32! (+ (+ w (* 32 idx)) 4) temp)
          (mmap/i32! (+ (+ w (* 32 idx)) 8) temp)
          (mmap/i32! (+ (+ w (* 32 idx)) 12) 1)
          (mmap/i32! (+ (+ w (* 32 idx)) 16) namelen)
          (mmap/i32! (+ (+ w (* 32 idx)) 20) lstart)
          (mmap/i64! (+ (+ w (* 32 idx)) 24) temp)
          (recur (inc nl) (inc nl) 0x811c9dc5 (inc rows) b w -1 0 0 0))
        (if (= (bit-and (mmap/i32 (+ w (* 32 idx))) 0xFFFFFFFF) h)
          (if (= (mmap/i32 (+ (+ w (* 32 idx)) 16)) namelen)
            (do
              (if (< temp (mmap/i32 (+ (+ w (* 32 idx)) 4)))
                (mmap/i32! (+ (+ w (* 32 idx)) 4) temp)
                nil)
              (if (> temp (mmap/i32 (+ (+ w (* 32 idx)) 8)))
                (mmap/i32! (+ (+ w (* 32 idx)) 8) temp)
                nil)
              (let [c1 (+ (mmap/i32 (+ (+ w (* 32 idx)) 12)) 1)
                    sm (+ (mmap/i64 (+ (+ w (* 32 idx)) 24)) temp)]
                (mmap/i32! (+ (+ w (* 32 idx)) 12) c1)
                (mmap/i64! (+ (+ w (* 32 idx)) 24) sm)
                (recur (inc nl) (inc nl) 0x811c9dc5 (inc rows) b w -1 0 0 0)))
            (recur lstart p h rows b w (bit-and (inc idx) 4095) temp namelen nl))
          (recur lstart p h rows b w (bit-and (inc idx) 4095) temp namelen nl)))
      (>= lstart end) rows
      :else
      (if (not= (mmap/u8 (+ b p)) 0x3B)
        (recur lstart (inc p)
               (bit-and (* (bit-xor h (mmap/u8 (+ b p))) 0x01000193) 0xFFFFFFFF)
               rows b w -1 0 0 0)
        ;; ';' at p: the temp field is [-]d.d or [-]dd.d; the newline's position is arithmetic (perf-1brc F1)
        (if (= (mmap/u8 (+ b (+ p 1))) 0x2D)
          (if (= (mmap/u8 (+ b (+ p 3))) 0x2E)
            (recur lstart p h rows b w (bit-and h 4095)
                   (- 0
                      (+ (* (- (mmap/u8 (+ b (+ p 2))) 0x30) 10)
                         (- (mmap/u8 (+ b (+ p 4))) 0x30)))
                   (- p lstart) (+ p 5))
            (recur lstart p h rows b w (bit-and h 4095)
                   (- 0
                      (+ (* (- (mmap/u8 (+ b (+ p 2))) 0x30) 100)
                         (* (- (mmap/u8 (+ b (+ p 3))) 0x30) 10)
                         (- (mmap/u8 (+ b (+ p 5))) 0x30)))
                   (- p lstart) (+ p 6)))
          (if (= (mmap/u8 (+ b (+ p 2))) 0x2E)
            (recur lstart p h rows b w (bit-and h 4095)
                   (+ (* (- (mmap/u8 (+ b (+ p 1))) 0x30) 10)
                      (- (mmap/u8 (+ b (+ p 3))) 0x30))
                   (- p lstart) (+ p 4))
            (recur lstart p h rows b w (bit-and h 4095)
                   (+ (* (- (mmap/u8 (+ b (+ p 1))) 0x30) 100)
                      (* (- (mmap/u8 (+ b (+ p 2))) 0x30) 10)
                      (- (mmap/u8 (+ b (+ p 4))) 0x30))
                   (- p lstart) (+ p 5))))))))

;; the window's slots as the worker's numbers-only entries [lstart p min sum max count] -- the shape the merge reads
(defn table->entries [w]
  (loop [i 0
         out []]
    (if (>= i TABLE-SIZE)
      out
      (let [cnt (mmap/i32 (+ (+ w (* 32 i)) 12))]
        (recur (inc i)
               (if (> cnt 0)
                 (let [ls (mmap/i32 (+ (+ w (* 32 i)) 20))]
                   (conj out
                         [ls
                          (+ ls (mmap/i32 (+ (+ w (* 32 i)) 16)))
                          (mmap/i32 (+ (+ w (* 32 i)) 4))
                          (mmap/i64 (+ (+ w (* 32 i)) 24))
                          (mmap/i32 (+ (+ w (* 32 i)) 8))
                          cnt]))
                 out))))))

;; a chunk: the rows whose first byte lies in [start, end) -- scanned in place by scan-rows into the worker's window
;; (reserved by the caller, on the worker), then read out as entries
(defn process-chunk [b start end w]
  (scan-rows b start end w)
  (table->entries w))

;; The name's bytes, [lstart, pend) -- BYTE offsets in the segment, read in place as a FRESH string leaf (mmap/bytes
;; at the segment's leaf bytes): a `.substring` of a large input answered a slice the merge's map hashing and the
;; format's `str` handled 2-3x slower (MEASURED, perf-1brc-revive tbench3/tbench4). NOT `.charAt` per byte (code-point
;; indexing, O(i) per call; MEASURED L05 C17, 2026-10-13).
(defn bytes->str [b lstart pend]
  (mmap/bytes (+ (+ (vs.core/rt-addr b) 24) lstart) (- pend lstart)))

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
  "The chunk/future/merge machinery over one segment buffer, the hot loop in the rung (F2, as bench_parallel_wasm.vs):
   the segment's bytes read in place, one window per worker reserved HERE on main before any future exists (a
   worker-side reserve raced the other workers' allocations). Returns the per-segment merged map name -> [min sum max count]."
  [b]
  (let [len (count b)
        base (+ (vs.core/rt-addr b) 24)
        chunk-size (quot (+ len (dec nworkers)) nworkers)
        windows (loop [i 0
                       ws []]
                  (if (>= i nworkers)
                    ws
                    (recur (inc i) (conj ws (mmap/reserve! 1048576)))))
        futures (loop [i 0
                       futs []]
                  (if (>= i nworkers)
                    futs
                    (let [s (* i chunk-size)
                          e (if (< (* (inc i) chunk-size) len)
                              (* (inc i) chunk-size)
                              len)
                          w (nth windows i)]
                      (recur (inc i)
                             (if (< s len)
                               (conj futs
                                     (thread-future (fn []
                                                      (process-chunk base s e w))))
                               futs)))))]
    (reduce (fn [m fut]
              (reduce (fn [m entry]
                        (let [name (bytes->str b (nth entry 0) (nth entry 1))
                              mn (nth entry 2)
                              sm (nth entry 3)
                              mx (nth entry 4)
                              cnt (nth entry 5)]
                          (if-let [s (get m name)]
                            (assoc m name
                                   [(if (< mn (nth s 0)) mn (nth s 0))
                                    (+ (nth s 1) sm)
                                    (if (> mx (nth s 2)) mx (nth s 2))
                                    (+ (nth s 3) cnt)])
                            (assoc m name [mn sm mx cnt])))) m (thread-join fut)))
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

;; Dump format (orchestrator-facing): one line per station,
;; name|min|sum|max|count with integer tenths — the external merge is exact.
(def dump-lines
  (map (fn [name]
         (let [v (get merged name)]
           (str name "|" (nth v 0) "|" (nth v 1) "|" (nth v 2) "|" (nth v 3))))
       (sort (keys merged))))
(println (clojure.string/join "\n" dump-lines))
