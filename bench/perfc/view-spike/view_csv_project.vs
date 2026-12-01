(ns museum.view-csv-project)
;; SPIKE — perf-C (2026-12-01): the museum's c02 csv_project (disk -> disk) as a CURSOR over the file's bytes.
;; The source is the file read through a window (wasi/pread!); the cursor is a byte offset in it; a row's fields are found in
;; place — two byte runs and two numbers, held in the loop's locals, never a string, a vector or a map — the step filters and
;; projects, and the sink writes the output row's bytes straight into an output window, appended to the file a window at a
;; time. Same input, same output bytes and the same `rows N` line as bench/museum/c02-disk-to-disk/csv_project.vs.
;; args: <input-file> <output-file>
(def IB (mmap/reserve! 65536))   ;; the input window
(def OB (mmap/reserve! 65536))   ;; the output window
(def CHUNK 30000)                ;; bytes asked a read: an output row is no longer than its input row plus a few bytes

;; the rows whole in the input window's first lim bytes, as ONE loop over longs (no call, no value built): mode 0 reads the
;; row's bytes — the cursor p, the two runs' bounds and the two numbers; modes 1 and 2 copy the product and region runs into
;; the output window; mode 3 finds the dollars' leading power of ten, mode 4 writes its digits, then the cents and the newline.
;; Answers rows * 65536 + the output offset.
(defn scan [lim]
  (let [ib (long IB) ob (long OB)]
    (loop [p 0 o 0 rows 0 fld 0 rs 0 re 0 ps 0 pe 0 qty 0 cents 0 m 0 k 0 v 0 dv 1]
      (if (= m 0)
        (if (< p lim)
          (let [b (mmap/u8 (+ ib p))]
            (if (= b 44)
              (if (= fld 0)
                (recur (inc p) o rows 1 rs p (inc p) pe qty cents 0 0 0 1)
                (if (= fld 1)
                  (recur (inc p) o rows 2 rs re ps p qty cents 0 0 0 1)
                  (recur (inc p) o rows (inc fld) rs re ps pe qty cents 0 0 0 1)))
              (if (= b 10)
                (if (> qty 6)
                  (recur (inc p) o (inc rows) 0 rs re ps pe qty cents 1 ps 0 1)
                  (recur (inc p) o (inc rows) 0 (inc p) 0 0 0 0 0 0 0 0 1))
                (if (= fld 2)
                  (recur (inc p) o rows fld rs re ps pe (+ (* qty 10) (- b 48)) cents 0 0 0 1)
                  (if (= fld 3)
                    (recur (inc p) o rows fld rs re ps pe qty (+ (* cents 10) (- b 48)) 0 0 0 1)
                    (recur (inc p) o rows fld rs re ps pe qty cents 0 0 0 1))))))
          (+ (* rows 65536) o))
        (if (= m 1)
          (if (< k pe)
            (do (mmap/u8! (+ ob o) (mmap/u8 (+ ib k))) (recur p (inc o) rows fld rs re ps pe qty cents 1 (inc k) 0 1))
            (do (mmap/u8! (+ ob o) 9) (recur p (inc o) rows fld rs re ps pe qty cents 2 rs 0 1)))
          (if (= m 2)
            (if (< k re)
              (do (mmap/u8! (+ ob o) (mmap/u8 (+ ib k))) (recur p (inc o) rows fld rs re ps pe qty cents 2 (inc k) 0 1))
              (do (mmap/u8! (+ ob o) 9) (recur p (inc o) rows fld rs re ps pe qty cents 3 0 (* qty cents) 1)))
            (if (= m 3)
              ;; v is the row's total in cents: dv climbs to the leading power of ten of its dollars
              (if (< (quot (quot v 100) dv) 10)
                (recur p o rows fld rs re ps pe qty cents 4 (rem v 100) (quot v 100) dv)
                (recur p o rows fld rs re ps pe qty cents 3 0 v (* dv 10)))
              ;; mode 4: v the dollars still to write, dv its digit's power, k the cents
              (if (> dv 0)
                (do (mmap/u8! (+ ob o) (+ 48 (quot v dv))) (recur p (inc o) rows fld rs re ps pe qty cents 4 k (rem v dv) (quot dv 10)))
                (do (mmap/u8! (+ ob o) 46)
                    (mmap/u8! (+ ob (+ o 1)) (+ 48 (quot k 10)))
                    (mmap/u8! (+ ob (+ o 2)) (+ 48 (rem k 10)))
                    (mmap/u8! (+ ob (+ o 3)) 10)
                    (recur p (+ o 4) rows 0 p 0 0 0 0 0 0 0 0 1))))))))))
;; the offset just past the last newline in the window's first n bytes (0 when it holds none)
(defn last-row-end [n]
  (let [ib (long IB)] (loop [k (dec n)] (if (< k 0) 0 (if (= (mmap/u8 (+ ib k)) 10) (inc k) (recur (dec k)))))))

(defn run [in out]
  (let [fd (wasi/open in) ib (long IB) ob (long OB)]
    (wasi/path-write out "" 0)
    (loop [pos 0 rows 0]
      (let [got (long (wasi/pread! fd pos ib CHUNK))]
        (if (<= got 0)
          (do (wasi/close fd) rows)
          (let [end (last-row-end got)
                ;; the file's last row may end without a newline: it is whole when the read came back short
                tail? (if (= end 0) true (if (< got CHUNK) (< end got) false))
                lim (if tail? (do (mmap/u8! (+ ib got) 10) (inc got)) end)
                r (scan lim)
                o (bit-and r 65535)]
            (if (> o 0) (wasi/path-write out (mmap/bytes ob o) 1) nil)
            (recur (+ pos (if tail? got end)) (+ rows (bit-shift-right r 16)))))))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[in out] *command-line-args*
      [units allocs ns] (measure #(run in out))]
  (println "rows" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
