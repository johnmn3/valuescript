;; 1BRC — the VANILLA program (perf-1brc-vanilla, 2026-10-25). Output byte-identical to the reference
;; (jsref.mjs / cfast): `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is
;; round-half-away-from-zero over tenths.
;;
;; THE FOLD (2026-11-13, on the operator's direct order): the work spot of this program — the per-line
;; string fold (slurp the whole file, split-lines into millions of strings, then per line index-of +
;; two subs + parse-long + a transient-map assoc on the string) — is REPLACED by the byte-window fold
;; from bench_stream.vs, transplanted whole: the file is split into byte ranges, each range is read
;; block by block straight into a worker window and scanned IN PLACE (8-byte SWAR scan for ';', the
;; branchless temperature parse, a word hash) into a 4096-slot open-addressing station table held in
;; the window itself (hash, name length) — no per-line strings, no per-row allocation; a station's
;; name bytes are copied into the window once, at first sight. Windows merge in the rung and format.
;; What stays vanilla is the program's contract: same file, same arguments (the chunk-lines argument
;; is still accepted; ranges are byte ranges now, not line chunks), same output, same MAIN phase
;; accounting (slurp = open+size, split = the range partition, fold = the workers' scan + the merge,
;; format = strings + sort + print). bench_stream.vs remains the reference shape this fold came from.
;;
;;   vs-mesh vanilla_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-1brc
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

;; Window layout (one (mmap/reserve!) per range, on the worker): the table @0 (4096 slots × 32 B:
;; hash @0, min @4, max @8, count @12, name length @16, name offset @20 (into the names area),
;; sum i64 @24), a header @131072 (the names top @0), the names area @131088 (64 KiB), the data
;; block @262144 (range bytes + 64 KiB of slack for the word loads).
(def HDR 131072)
(def NAMES 131088)
(def DATA 262144)

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

;; ranges are byte ranges of about this size, aligned to row starts; the scan reads each range in
;; one go (the data block holds it whole)
(def range-size 1048576)
(def block-size 8388608)

(def t0 (System/nanoTime))
(def fsize
  (let [fd (wasi/open file)]
    (if (nil? fd)
      (throw (ex-info (str "cannot open " file) {}))
      (let [n (wasi/file-size fd)]
        (wasi/close fd)
        n))))
(def t-slurp (System/nanoTime))

;; the byte ranges: [s, e) pairs covering the file; fold-range aligns each end to a row start
(def ranges
  (loop [s 0
         out []]
    (if (>= s fsize)
      out
      (recur (+ s range-size) (conj out [s (min (+ s range-size) fsize)])))))
(def t-split (System/nanoTime))

;; the rows of [start, end) of the data at b, scanned into the table at w; answers the row count, the names top kept in
;; the window's header. Every byte offset is relative to b (the block), so a new station's name is copied into the
;; names area as its slot is made (the `cpk` state).
(defn scan-rows [b0 start end w0]
  (loop [lstart start
         p start
         h 0
         rows 0
         b b0
         w w0
         idx -1
         temp 0
         namelen 0
         nl 0
         cpk -1
         ntop (bit-or (mmap/i32 (unchecked-add w 131072)) 0)]
    (cond
      ;; the probe of slot idx; cpk is the key-compare offset here (the cond reads idx first, so cpk is free while
      ;; idx >= 0): 0 on entry to each slot, + 8 per matching word
      (>= idx 0)
      (if (= (mmap/i32 (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 12)) 0)
        (do
          (mmap/i32! (unchecked-add w (bit-shift-left idx 5)) h)
          (mmap/i32! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 4) temp)
          (mmap/i32! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 8) temp)
          (mmap/i32! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 12) 1)
          (mmap/i32! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 16) namelen)
          (mmap/i32! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 20) ntop)
          (mmap/i64! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 24) temp)
          (recur lstart p h rows b w -1 temp namelen nl 0 ntop))
        (if (= (bit-and (mmap/i32 (unchecked-add w (bit-shift-left idx 5))) 0xFFFFFFFF) h)
          (if (= (mmap/i32 (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 16)) namelen)
            ;; the full key compare: the word at key offset cpk of the row's name against the slot's stored name; the
            ;; last word (rk <= 8 bytes left) masked by two left shifts of 4·(8-rk) bits each (one shift of 64 would be
            ;; a shift of 0)
            (let [d (bit-xor (mmap/i64 (unchecked-add b (unchecked-add lstart cpk)))
                             (mmap/i64 (unchecked-add (unchecked-add w 131088) (unchecked-add (mmap/i32 (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 20)) cpk))))
                  rk (unchecked-subtract namelen cpk)]
              (if (> rk 8)
                (if (= d 0)
                  (recur lstart p h rows b w idx temp namelen nl (unchecked-add cpk 8) ntop)
                  (recur lstart p h rows b w (bit-and (unchecked-inc idx) 4095) temp namelen nl 0 ntop))
                (if (= (bit-shift-left (bit-shift-left d (bit-shift-left (unchecked-subtract 8 rk) 2)) (bit-shift-left (unchecked-subtract 8 rk) 2)) 0)
                  (do
                    (if (< temp (mmap/i32 (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 4)))
                      (mmap/i32! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 4) temp)
                      nil)
                    (if (> temp (mmap/i32 (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 8)))
                      (mmap/i32! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 8) temp)
                      nil)
                    (let [c1 (unchecked-add (mmap/i32 (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 12)) 1)
                          sm (unchecked-add (mmap/i64 (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 24)) temp)]
                      (mmap/i32! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 12) c1)
                      (mmap/i64! (unchecked-add (unchecked-add w (bit-shift-left idx 5)) 24) sm)
                      (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) b w -1 0 0 0 -1 ntop)))
                  (recur lstart p h rows b w (bit-and (unchecked-inc idx) 4095) temp namelen nl 0 ntop))))
            (recur lstart p h rows b w (bit-and (unchecked-inc idx) 4095) temp namelen nl 0 ntop))
          (recur lstart p h rows b w (bit-and (unchecked-inc idx) 4095) temp namelen nl 0 ntop)))
      (>= cpk 0)
      (if (< cpk namelen)
        (do
          (mmap/u8! (unchecked-add (unchecked-add w 131088) (unchecked-add ntop cpk)) (mmap/u8 (unchecked-add b (unchecked-add lstart cpk))))
          (recur lstart p h rows b w -1 temp namelen nl (unchecked-inc cpk) ntop))
        (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) b w -1 0 0 0 -1 (unchecked-add ntop namelen)))
      (>= lstart end)
      (do (mmap/i32! (unchecked-add w 131072) ntop) rows)
      :else
      (let [x (bit-xor (mmap/i64 (unchecked-add b p)) 4268070197446523707)
            t (bit-and (bit-and (unchecked-subtract x 72340172838076673) (bit-xor x -1)) -9187201950435737472)]
        (if (= t 0)
          (recur lstart (unchecked-add p 8) (unchecked-multiply (bit-xor h (bit-xor x 4268070197446523707)) -7046029254386353131) rows b w -1 0 0 0 -1 ntop)
          (let [lb (bit-and t (unchecked-subtract 0 t))
                pos (unchecked-subtract (unsigned-bit-shift-right (unchecked-multiply (bit-and (unchecked-subtract lb 1) 72340172838076673) 72340172838076673) 56) 1)
                hw (unchecked-multiply (bit-xor h (bit-and (bit-xor x 4268070197446523707) (unchecked-subtract (bit-shift-left 1 (bit-shift-left pos 3)) 1))) -7046029254386353131)
                hk (bit-and (bit-xor hw (unsigned-bit-shift-right hw 29)) 0xFFFFFFFF)
                tw (bit-or (mmap/i64 (unchecked-add b (unchecked-add p (unchecked-add pos 1)))) 0)
                m (bit-and (bit-xor tw -1) 0x10101000)
                lb2 (bit-and m (unchecked-subtract 0 m))
                dsp (unchecked-add 12 (unchecked-add (bit-shift-left (bit-and (unsigned-bit-shift-right lb2 20) 1) 3) (bit-shift-left (bit-and (unsigned-bit-shift-right lb2 28) 1) 4)))
                sg (bit-shift-right (bit-shift-left (bit-xor tw -1) 59) 63)
                digits (bit-and (bit-shift-left (bit-and tw (bit-xor (bit-and sg 0xFF) -1)) (unchecked-subtract 28 dsp)) 64425496320)
                av (bit-and (unsigned-bit-shift-right (unchecked-multiply digits 1678376961) 32) 0x3FF)]
            (recur lstart p hk rows b w (bit-and hk 4095) (unchecked-subtract (bit-xor av sg) sg) (unchecked-subtract (unchecked-add p pos) lstart) (unchecked-add (unchecked-add p pos) (unchecked-add (unsigned-bit-shift-right dsp 3) 3)) 0 ntop)))))))

;; the offset of the byte after the first newline at or after `at` in the file (a row's start): 256 bytes read at `at`
;; into the window's data block (a row is at most ~107 bytes)
(defn row-start [fd at w]
  (let [got (wasi/pread! fd at (+ w DATA) 256)]
    (loop [k 0]
      (if (>= k got)
        (+ at got)
        (if (= (mmap/u8 (+ (+ w DATA) k)) 10)
          (+ at (inc k))
          (recur (inc k)))))))

;; the index of the last newline in the n bytes at a (-1 when none)
(defn last-newline [a n]
  (loop [k (dec n)]
    (if (< k 0)
      -1
      (if (= (mmap/u8 (+ a k)) 10)
        k
        (recur (dec k))))))

;; one range's fold: the rows starting in [s, e) of the file, read into the window at w and scanned in place;
;; answers [w rows]
(defn fold-range [path s e w]
  (let [fd (wasi/open path)
        rs (if (= s 0) 0 (row-start fd (dec s) w))
        re (if (>= e fsize) fsize (row-start fd (dec e) w))]
    (mmap/i32! (+ w HDR) 0)
    (loop [pos rs
           rows 0]
      (if (>= pos re)
        (do
          (wasi/close fd)
          [w rows])
        (let [want (min block-size (- re pos))
              got (wasi/pread! fd pos (+ w DATA) want)]
          (if (<= got 0)
            (throw (ex-info (str "read failed at " pos) {}))
            (let [lim (if (< (+ pos got) re)
                        (inc (last-newline (+ w DATA) got))
                        got)]
              (recur (+ pos lim)
                     (+ rows (scan-rows (- (+ w DATA) 8) 8 (+ lim 8) w))))))))))

;; the slots of window src merged into window dst (the first range's), in the rung: a station new to dst gets a slot
;; and its name bytes copied into dst's names area
(defn merge-window [dst0 src0]
  (loop [i 0
         dst dst0
         src src0
         idx -1
         cpk -1
         ntop (bit-or (mmap/i32 (unchecked-add dst 131072)) 0)]
    (cond
      ;; the probe of dst's slot idx for src's slot i; cpk is the key-compare offset here, as in scan-rows. A new slot
      ;; leaves the probe (idx -1) with cpk 0, so the (>= cpk 0) arm copies its name before i moves on
      (>= idx 0)
      (if (= (mmap/i32 (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 12)) 0)
        (do
          (mmap/i32! (unchecked-add dst (bit-shift-left idx 5)) (mmap/i32 (unchecked-add src (bit-shift-left i 5))))
          (mmap/i32! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 4) (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 4)))
          (mmap/i32! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 8) (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 8)))
          (mmap/i32! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 12) (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 12)))
          (mmap/i32! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 16) (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 16)))
          (mmap/i32! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 20) ntop)
          (mmap/i64! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 24) (mmap/i64 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 24)))
          (recur i dst src -1 0 ntop))
        (if (= (mmap/i32 (unchecked-add dst (bit-shift-left idx 5))) (mmap/i32 (unchecked-add src (bit-shift-left i 5))))
          (if (= (mmap/i32 (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 16)) (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 16)))
            ;; the full key compare, as scan-rows': dst's stored name against src's, word cpk, the last word masked
            (let [d (bit-xor (mmap/i64 (unchecked-add (unchecked-add dst 131088) (unchecked-add (mmap/i32 (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 20)) cpk)))
                             (mmap/i64 (unchecked-add (unchecked-add src 131088) (unchecked-add (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 20)) cpk))))
                  rk (unchecked-subtract (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 16)) cpk)]
              (if (> rk 8)
                (if (= d 0)
                  (recur i dst src idx (unchecked-add cpk 8) ntop)
                  (recur i dst src (bit-and (unchecked-inc idx) 4095) 0 ntop))
                (if (= (bit-shift-left (bit-shift-left d (bit-shift-left (unchecked-subtract 8 rk) 2)) (bit-shift-left (unchecked-subtract 8 rk) 2)) 0)
                  (do
                    (if (< (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 4)) (mmap/i32 (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 4)))
                      (mmap/i32! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 4) (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 4)))
                      nil)
                    (if (> (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 8)) (mmap/i32 (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 8)))
                      (mmap/i32! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 8) (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 8)))
                      nil)
                    (let [c1 (unchecked-add (mmap/i32 (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 12)) (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 12)))
                          sm (unchecked-add (mmap/i64 (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 24)) (mmap/i64 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 24)))]
                      (mmap/i32! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 12) c1)
                      (mmap/i64! (unchecked-add (unchecked-add dst (bit-shift-left idx 5)) 24) sm)
                      (recur (unchecked-inc i) dst src -1 -1 ntop)))
                  (recur i dst src (bit-and (unchecked-inc idx) 4095) 0 ntop))))
            (recur i dst src (bit-and (unchecked-inc idx) 4095) 0 ntop))
          (recur i dst src (bit-and (unchecked-inc idx) 4095) 0 ntop)))
      (>= cpk 0)
      (if (< cpk (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 16)))
        (do
          (mmap/u8! (unchecked-add (unchecked-add dst 131088) (unchecked-add ntop cpk))
                    (mmap/u8 (unchecked-add (unchecked-add src 131088) (unchecked-add (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 20)) cpk))))
          (recur i dst src -1 (unchecked-inc cpk) ntop))
        (recur (unchecked-inc i) dst src -1 -1 (unchecked-add ntop (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 16)))))
      (>= i 4096)
      (do (mmap/i32! (unchecked-add dst 131072) ntop) nil)
      :else
      (if (= (mmap/i32 (unchecked-add (unchecked-add src (bit-shift-left i 5)) 12)) 0)
        (recur (unchecked-inc i) dst src -1 -1 ntop)
        (recur i dst src (bit-and (mmap/i32 (unchecked-add src (bit-shift-left i 5))) 4095) 0 ntop)))))

(defn fmt-tenths [v]
  (let [neg (neg? v)
        a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a)
        a (if neg (- a) a)
        q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

;; the merged window's entries as strings "name=min/mean/max"
(defn window->strings [w]
  (loop [i 0
         out []]
    (if (>= i 4096)
      out
      (let [cnt (mmap/i32 (+ (+ w (* 32 i)) 12))]
        (recur (inc i)
               (if (> cnt 0)
                 (conj out
                       (str (mmap/bytes (+ (+ w NAMES) (mmap/i32 (+ (+ w (* 32 i)) 20))) (mmap/i32 (+ (+ w (* 32 i)) 16)))
                            "="
                            (fmt-tenths (mmap/i32 (+ (+ w (* 32 i)) 4))) "/"
                            (fmt-tenths (round-div (mmap/i64 (+ (+ w (* 32 i)) 24)) cnt)) "/"
                            (fmt-tenths (mmap/i32 (+ (+ w (* 32 i)) 8)))))
                 out))))))

;; ---- the fold: one future per byte range, each folding into its own window; windows merged in order ----
(def futures
  (mapv (fn [[s e]]
          (thread-future
            (fn []
              (let [w (mmap/reserve! (+ DATA (+ range-size 65536)))]
                (fold-range file s e w)))))
        ranges))

(def results
  (loop [fs futures
         out []]
    (if (empty? fs) out (recur (rest fs) (conj out (thread-join (first fs)))))))

(def dst
  (if (empty? results)
    (let [w (mmap/reserve! (+ DATA (+ range-size 65536)))]
      (mmap/i32! (+ w HDR) 0)
      w)
    (nth (first results) 0)))
(loop [rs (rest results)]
  (if (empty? rs)
    nil
    (do (merge-window dst (nth (first rs) 0))
        (recur (rest rs)))))
(def t-fold (System/nanoTime))

(def entries (sort (window->strings dst)))
(println (str "{" (clojure.string/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map #(nth % 1) results))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)))
