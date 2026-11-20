;; 1BRC — the MAPPED streaming bench (perf-1brc-stream, 2026-10-25): bench_stream.vs's loop and merge, with every
;; worker's block MAPPED over its window by the mesh host instead of read into it — `vs-mesh` under VS_MESH_MMAP=1
;; serves the eve-mmap doorbell's MAP-RANGE op (op 10: a file's page-aligned byte range mmap'd MAP_PRIVATE | MAP_FIXED
;; | MAP_POPULATE over the window; vs/hosts/eve-mmap/NOTES.md for the protocol). The file's pages appear in the slab
;; straight from the page cache: no WASI call, no copy. wasmtime only (node has no mmap); the windows are reserved on
;; main before the futures exist, so this bench also runs on a core without claim_regions.
;;
;;   VS_MESH_MMAP=1 vs-mesh bench_mmap.threads.wasm --workers N -- <file> <N> [<block-bytes> [phases]]
;;
(ns brc-mmap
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

(def HDR 131072)
(def NAMES 131088)
(def DATA 262144)

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def nworkers (or (parse-long (second args)) 4))
(def block-size (or (parse-long (nth args 2 nil)) 8388608))
(def phases (= "phases" (nth args 3 nil)))

(def t-start (System/nanoTime))
(def DB 2147418112)   ;; the eve-mmap doorbell page (0x7FFF0000), served by vs-mesh under VS_MESH_MMAP=1
(when (not= 1 (mmap/load-i32 (+ DB 52)))
  (throw (ex-info "no doorbell: run under vs-mesh with VS_MESH_MMAP=1" {})))
(defn db-claim! []
  (loop []
    (let [w (mmap/cas-i32! DB 0 3)]
      (if (= w 0) nil (do (mmap/wait-i32 DB w 0.2) (recur))))))
(defn db-wait! []
  (loop []
    (if (= 2 (mmap/load-i32 DB)) nil (do (mmap/wait-i32 DB 1 0.2) (recur)))))
;; MAP-RANGE: the file's [off, off+len) mapped over the window at addr (off and len 4 KiB multiples, addr 64 KiB
;; aligned); answers the file's size
(defn map-range! [addr len off path]
  (db-claim!)
  (mmap/store-i32! (+ DB 4) 10)
  (mmap/store-i32! (+ DB 8) addr)
  (mmap/i64! (+ DB 16) len)
  (mmap/i64! (+ DB 24) off)
  (mmap/store-i32! (+ DB 48) (mmap/bytes! (+ DB 64) path))
  (mmap/store-i32! DB 1)
  (db-wait!)
  (let [r (mmap/load-i32 (+ DB 32))
        sz (mmap/i64 (+ DB 40))]
    (mmap/store-i32! DB 0)
    (if (not= r 0) (throw (ex-info (str "map-range errno " r) {:errno r})) sz)))
(def windows
  (loop [i 0 ws []]
    (if (>= i nworkers) ws (recur (inc i) (conj ws (mmap/reserve! (+ DATA (+ block-size 65536))))))))
(def fsize (map-range! (+ (nth windows 0) DATA) 4096 0 file))
(def chunk-size (quot (+ fsize (dec nworkers)) nworkers))

;; the rows of [start, end) of the data at b, scanned into the table at w; answers the row count, the names top kept in
;; the window's header. Every byte offset is relative to b (the block), so a new station's name is copied into the
;; names area as its slot is made (the `cpk` state).
(defn scan-rows [b0 start end w0 ntop0]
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
         ntop (unchecked-subtract ntop0 1)]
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
        (let [cb (bit-or (mmap/u8 (unchecked-add b (unchecked-add lstart cpk))) 0)]
          (mmap/u8! (unchecked-add (unchecked-add w 131088) (unchecked-add ntop cpk)) cb)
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

;; the offset of the byte after the first newline at or after `at` in the file (a row's start): two pages mapped
(defn row-start [at w]
  (let [al (* 4096 (quot at 4096))
        d (- at al)]
    (map-range! (+ w DATA) 8192 al file)
    (loop [k d]
      (if (>= k 8192)
        (throw (ex-info "no newline within 8 KiB" {:at at}))
        (if (= (mmap/u8 (+ (+ w DATA) k)) 10)
          (+ al (inc k))
          (recur (inc k)))))))

;; the index of the last newline in the n bytes at a (-1 when none)
(defn last-newline [a n]
  (loop [k (dec n)]
    (if (< k 0)
      -1
      (if (= (mmap/u8 (+ a k)) 10)
        k
        (recur (dec k))))))

;; worker i's rows, block by block: each block of the file MAPPED over the window's data area (page-aligned offset,
;; the data at +delta), scanned in place; answers [rows blocks ms]
(defn process-range [path i w]
  (let [t0 (System/nanoTime)
        s (* i chunk-size)
        e (min (* (inc i) chunk-size) fsize)
        rs (if (= i 0) 0 (row-start (dec s) w))
        re (if (>= e fsize) fsize (row-start (dec e) w))]
    (mmap/i32! (+ w HDR) 0)
    (loop [pos rs
           rows 0
           blocks 0]
      (if (>= pos re)
        [rows blocks (quot (- (System/nanoTime) t0) 1000000)]
        (let [want (min block-size (- re pos))
              al (* 4096 (quot pos 4096))
              d (- pos al)
              maplen (* 4096 (quot (+ (+ d want) 4103) 4096))]
          (map-range! (+ w DATA) maplen al path)
          (let [b (+ (+ w DATA) d)
                lim (if (< (+ pos want) re) (inc (last-newline b want)) want)]
            (recur (+ pos lim)
                   (+ rows (scan-rows (- b 8) 8 (+ lim 8) w (+ (mmap/i32 (+ w HDR)) 1)))
                   (inc blocks))))))))

;; the slots of window src merged into window dst (the first worker's), in the rung: a station new to dst gets a slot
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

(def t-spawn (System/nanoTime))
(def futures
  (loop [i 0
         futs []]
    (if (>= i nworkers)
      futs
      (recur (inc i)
             (conj futs
                   (thread-future
                     (let [w (nth windows i)]
                       (fn []
                         (let [r (process-range file i w)]
                           [w (nth r 0) (nth r 1) (nth r 2)])))))))))

(def results
  (loop [fs futures
         out []]
    (if (empty? fs) out (recur (rest fs) (conj out (thread-join (first fs)))))))
(def t-join (System/nanoTime))

(def dst (nth (first results) 0))
(loop [rs (rest results)]
  (if (empty? rs)
    nil
    (do (merge-window dst (nth (first rs) 0))
        (recur (rest rs)))))
(def t-merge (System/nanoTime))

(defn print-out [w]
  (let [entries (sort (window->strings w))]
    (println (str "{" (clojure.string/join ", " entries) "}"))
    (println (str "stations=" (count entries)))))
(print-out dst)
(when phases
  (loop [rs results i 0]
    (if (empty? rs)
      nil
      (do (println "WORKER" i "rows" (nth (first rs) 1) "blocks" (nth (first rs) 2) "ms" (nth (first rs) 3))
          (recur (rest rs) (inc i)))))
  (println "MAIN rows" (reduce + 0 (map #(nth % 1) results))
           "open+spawn-ms" (quot (- t-spawn t-start) 1000000)
           "workers-ms" (quot (- t-join t-spawn) 1000000)
           "merge-ms" (quot (- t-merge t-join) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-merge) 1000000)))
