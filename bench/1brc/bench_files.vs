;; bench_files.vs -- 1BRC with PARALLEL LOADING (perf-1brc-revive F4, 2026-10-24): the input as K segment files, one
;; future per file; the worker that takes a file slurps it ON THE WORKER (its own WASI), scans it in place into its own
;; window with the bench's hot loop (scan-rows, identical to bench_parallel_wasm.vs), then copies the station names'
;; bytes into the window, so main reads every result -- numbers and names -- from the windows alone, never from a
;; worker's string (a worker's temporaries are its unit's). Main's serial share is then the merge and the output; the
;; file reads happen on the workers, in parallel. Existing rows only: slurp, vs.core/rt-addr, the mmap arms.
;;
;;   <host> bench_files.threads.wasm --workers N -- <nworkers> <file1> <file2> ...
;; Output: the bench's exactly (the merged `{name=min/mean/max, ...}` sorted by entry, then `stations=N`).
(ns brc-files
  (:require [vs.thread :refer [thread-future thread-join thread-worker-loop]]))

(def _worker-loop-keep thread-worker-loop)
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
;; a window (1 MiB, reserved on main): the slot table at +0 (4096 x 32 B), the names area at +131072
(def NAMES-OFF 131072)

(def args (filter #(not= "--" %) *command-line-args*))
(def nworkers (or (parse-long (first args)) 2))
(def files (vec (rest args)))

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


;; copy each station's name bytes from the input (at b) into the window's names area and record the name's window
;; offset in the slot's +20 word (lstart before); ONE loop, every local a rung long: i the slot, k the byte, top the
;; names area's fill
(defn copy-names [b0 w0]
  (loop [i 0 k 0 top 0 b b0 w w0]
    (if (>= i 4096)
      top
      (if (= (mmap/i32 (+ (+ w (* 32 i)) 12)) 0)
        (recur (inc i) 0 top b w)
        (if (< k (mmap/i32 (+ (+ w (* 32 i)) 16)))
          (do (mmap/u8! (+ (+ w NAMES-OFF) (+ top k)) (mmap/u8 (+ (+ b (mmap/i32 (+ (+ w (* 32 i)) 20))) k)))
              (recur i (inc k) top b w))
          (do (mmap/i32! (+ (+ w (* 32 i)) 20) top)
              (recur (inc i) 0 (+ top k) b w)))))))

;; a file's task on a worker: slurp it there, scan it into the window, copy the names; the window address is the answer
(defn process-file [path w]
  (let [s (slurp path)
        n (count s)
        b (+ (vs.core/rt-addr s) 24)]
    (scan-rows b 0 n w)
    (copy-names b w)
    w))

;; the window's slots as entries [name min sum max count] (the name decoded from the window's names area)
(defn window->entries [w]
  (loop [i 0 out []]
    (if (>= i TABLE-SIZE)
      out
      (let [cnt (mmap/i32 (+ (+ w (* 32 i)) 12))]
        (recur (inc i)
               (if (> cnt 0)
                 (conj out [(mmap/bytes (+ (+ w NAMES-OFF) (mmap/i32 (+ (+ w (* 32 i)) 20))) (mmap/i32 (+ (+ w (* 32 i)) 16)))
                            (mmap/i32 (+ (+ w (* 32 i)) 4))
                            (mmap/i64 (+ (+ w (* 32 i)) 24))
                            (mmap/i32 (+ (+ w (* 32 i)) 8))
                            cnt])
                 out))))))

(defn fmt-tenths [v]
  (let [neg (neg? v)
        a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a)
        a (if neg (- a) a)
        q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

;; one window per file, reserved on main before any future exists (a worker-side reserve races)
(def windows
  (loop [i 0 ws []]
    (if (>= i (count files)) ws (recur (inc i) (conj ws (mmap/reserve! 1048576))))))

(def futures
  (loop [i 0 futs []]
    (if (>= i (count files))
      futs
      (let [path (nth files i) w (nth windows i)]
        (recur (inc i) (conj futs (thread-future (fn [] (process-file path w)))))))))

(def merged
  (reduce (fn [m fut]
            (reduce (fn [m entry]
                      (let [name (nth entry 0)
                            mn (nth entry 1) sm (nth entry 2)
                            mx (nth entry 3) cnt (nth entry 4)]
                        (if-let [s (get m name)]
                          (assoc m name [(if (< mn (nth s 0)) mn (nth s 0))
                                        (+ (nth s 1) sm)
                                        (if (> mx (nth s 2)) mx (nth s 2))
                                        (+ (nth s 3) cnt)])
                          (assoc m name [mn sm mx cnt]))))
                    m (window->entries (thread-join fut))))
          {} futures))

(def entries
  (reduce (fn [v [name s]]
            (conj v (str name "="
                         (fmt-tenths (nth s 0)) "/"
                         (fmt-tenths (round-div (nth s 1) (nth s 3))) "/"
                         (fmt-tenths (nth s 2)))))
          [] merged))
(println (str "{" (clojure.string/join ", " (sort entries)) "}"))
(println (str "stations=" (count merged)))
