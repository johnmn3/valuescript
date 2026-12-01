(ns museum.view-lines-to-sink-b64
  (:require [vs.net :as net]
            [vs.host :as host]))
;; SPIKE — perf-C (2026-12-01): the museum's c03 lines_to_sink (disk -> socket) as a CURSOR over the file's bytes; the sink is
;; the output window, written to the socket a window at a time. Same bytes at the sink and the same `sent N` line as
;; bench/museum/c03-disk-to-socket/lines_to_sink.vs (its lines are ASCII, so a line's count is its bytes).
;; args: <input-file> <port>
(def IB (mmap/reserve! 65536))
(def OB (mmap/reserve! 65536))
(def CHUNK 20000)

;; ONE loop over longs: mode 0 reads a line to its newline (its spaces, and the token count as of its last non-space byte —
;; String.split's trailing empties dropped); modes 3 and 4 write a number's digits (v, from its leading power dv), then nx says
;; what follows: 1 the token count, 2 the line's bytes (mode 5) and its newline. Answers rows * 65536 + the output offset.
(defn scan [lim]
  (let [ib (long IB) ob (long OB)]
    (loop [p 0 o 0 rows 0 ls 0 sp 0 tk 0 m 0 k 0 v 0 dv 1 nx 0]
      (if (= m 0)
        (if (< p lim)
          (let [b (mmap/u8 (+ ib p))]
            (if (= b 10)
              (recur p o rows ls sp (if (> tk 0) tk (if (= p ls) 1 0)) 3 0 (- p ls) 1 1)
              (if (= b 32)
                (recur (inc p) o rows ls (inc sp) tk 0 0 0 1 0)
                (recur (inc p) o rows ls sp (inc sp) 0 0 0 1 0))))
          (+ (* rows 65536) o))
        (if (= m 3)
          (if (< (quot v dv) 10)
            (recur p o rows ls sp tk 4 k v dv nx)
            (recur p o rows ls sp tk 3 k v (* dv 10) nx))
          (if (= m 4)
            (if (> dv 0)
              (do (mmap/u8! (+ ob o) (+ 48 (quot v dv))) (recur p (inc o) rows ls sp tk 4 k (rem v dv) (quot dv 10) nx))
              (do (mmap/u8! (+ ob o) 32)
                  (if (= nx 1)
                    (recur p (inc o) rows ls sp tk 3 k tk 1 2)
                    (recur p (inc o) rows ls sp tk 5 ls 0 1 0))))
            ;; mode 5: the line's bytes, k from its start to the newline at p
            (if (< k p)
              (do (mmap/u8! (+ ob o) (mmap/u8 (+ ib k))) (recur p (inc o) rows ls sp tk 5 (inc k) 0 1 0))
              (do (mmap/u8! (+ ob o) 10) (recur (inc p) (inc o) (inc rows) (inc p) 0 0 0 0 0 1 0)))))))))
(defn last-row-end [n]
  (let [ib (long IB)] (loop [k (dec n)] (if (< k 0) 0 (if (= (mmap/u8 (+ ib k)) 10) (inc k) (recur (dec k)))))))

(defn run [in port]
  (let [fd (wasi/open in) ib (long IB) ob (long OB) h (net/connect "127.0.0.1" port)]
    (loop [pos 0 rows 0]
      (let [got (long (wasi/pread! fd pos ib CHUNK))]
        (if (<= got 0)
          (do (wasi/close fd) (net/close h) rows)
          (let [end (last-row-end got)
                tail? (if (= end 0) true (if (< got CHUNK) (< end got) false))
                lim (if tail? (do (mmap/u8! (+ ib got) 10) (inc got)) end)
                r (scan lim)
                o (bit-and r 65535)]
            ;; the window crosses the bridge as base64: the kernel encodes the run in one call, and a base64 payload takes the
            ;; frame writer's plain path (vs.host -frame-arg) — text with newlines is escaped a character at a time
            (if (> o 0) (host/net-write h (vs.core/rt-b64-encode (mmap/bytes ob o)) :b64) nil)
            (recur (+ pos (if tail? got end)) (+ rows (bit-shift-right r 16)))))))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[in port] *command-line-args*
      [units allocs ns] (measure #(run in (parse-long port)))]
  (println "sent" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
