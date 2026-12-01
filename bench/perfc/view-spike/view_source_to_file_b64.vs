(ns museum.view-source-to-file-b64
  (:require [vs.net :as net]
            [vs.host :as host]))
;; SPIKE — perf-C (2026-12-01): the museum's c04 source_to_file (socket -> disk) as a CURSOR over the bytes the socket hands
;; over: each read is copied once into the input window behind the unfinished line of the read before it, the cursor walks
;; the whole lines, and a kept line's bytes go straight to the output window, appended to the file a window at a time. Same
;; file bytes and the same `lines N` line as bench/museum/c04-socket-to-disk/source_to_file.vs.
;; args: <port> <output-file>
(def IB (mmap/reserve! 65536))
(def OB (mmap/reserve! 65536))

;; ONE loop over longs: mode 0 reads a line — at its first double quote, q becomes 1 when the bytes after it spell POST or PUT,
;; else 2 — and at its newline counts it; a kept line's bytes (its newline with them) are copied in mode 1.
;; Answers rows * 65536 + the output offset.
(defn scan [lim]
  (let [ib (long IB) ob (long OB)]
    (loop [p 0 o 0 rows 0 ls 0 q 0 m 0 k 0]
      (if (= m 0)
        (if (< p lim)
          (let [b (mmap/u8 (+ ib p))]
            (if (= b 10)
              (if (= q 1)
                (recur p o (inc rows) ls 0 1 ls)
                (recur (inc p) o (inc rows) (inc p) 0 0 0))
              (if (= b 34)
                (if (= q 0)
                  (let [c1 (mmap/u8 (+ ib (+ p 1))) c2 (mmap/u8 (+ ib (+ p 2))) c3 (mmap/u8 (+ ib (+ p 3))) c4 (mmap/u8 (+ ib (+ p 4)))]
                    (recur (inc p) o rows ls
                           (if (= c1 80)
                             (if (= c2 79) (if (= c3 83) (if (= c4 84) 1 2) 2) (if (= c2 85) (if (= c3 84) 1 2) 2))
                             2)
                           0 0))
                  (recur (inc p) o rows ls q 0 0))
                (recur (inc p) o rows ls q 0 0))))
          (+ (* rows 65536) o))
        (if (<= k p)
          (do (mmap/u8! (+ ob o) (mmap/u8 (+ ib k))) (recur p (inc o) rows ls q 1 (inc k)))
          (recur (inc p) o rows (inc p) 0 0 0))))))
(defn last-row-end [n]
  (let [ib (long IB)] (loop [k (dec n)] (if (< k 0) 0 (if (= (mmap/u8 (+ ib k)) 10) (inc k) (recur (dec k)))))))

(defn run [port out]
  (let [h (net/connect "127.0.0.1" port) ib (long IB) ob (long OB)]
    (wasi/path-write out "" 0)
    (loop [have 0 rows 0]
      (let [s (host/net-read h 30000 :b64)]   ; the bytes cross the bridge as base64: the kernel decodes the run in one call
        (if (nil? s)
          (let [r (if (> have 0) (do (mmap/u8! (+ ib have) 10) (scan (inc have))) 0)
                o (bit-and r 65535)]
            (if (> o 0) (wasi/path-write out (mmap/bytes ob o) 1) nil)
            (net/close h)
            (+ rows (bit-shift-right r 16)))
          (let [n (long (mmap/bytes! (+ ib have) (vs.core/rt-b64-decode s)))
                got (+ have n)
                end (last-row-end got)
                r (if (> end 0) (scan end) 0)
                o (bit-and r 65535)
                left (- got end)]
            (if (> o 0) (wasi/path-write out (mmap/bytes ob o) 1) nil)
            (if (> left 0) (if (> end 0) (mmap/copy! ib (+ ib end) left) nil) nil)
            (recur left (+ rows (bit-shift-right r 16)))))))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[port out] *command-line-args*
      [units allocs ns] (measure #(run (parse-long port) out))]
  (println "lines" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
