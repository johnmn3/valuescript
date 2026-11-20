;; ══ FRRANGE (box 2026-11-15): THE RANGED READS — every FileRange read is a pread of its OWN bytes ══════════════
;; Before: fr-materialise-text, file-slices, fr-tail-end and prog-h-file-slice-fold each read the WHOLE file
;; (wasi/path-read) and windowed it; the range hooks (first / lines / count / reduce) re-ran that per call. MEASURED on
;; pair 7a (c287ac62), vanilla_main over the deferred slurp: 25,192 ns/row vs 8,634 for the same program over an eager
;; string; 5M rows -> slab OOM. Now: a range is read with wasi/pread! of [off, end) only, in blocks of fr-block bytes
;; through ONE reusable window per thread (fr-win, mmap/reserve! once per thread), the line that crosses a block
;; edge carried to the next block; no reader ever reads bytes outside its range. partition-all over a range answers
;; newline-aligned sub-ranges of n lines (fr-partition-lines: one streaming newline count, no line made), so each
;; worker of (pmap f (partition-all n lines)) reads only its chunk; a sub-range is [path stamp off len] — the file's
;; identity plus the range, the content address the fold cache keys a unit by. Lines are the JVM's split-lines lines
;; of the whole text: a block's newline-terminated segment splits with a sentinel (no trailing-empty drop inside the
;; text), and a range ending at the file's end stops at E (fr-tail-end: the trailing run of empty lines dropped).
(defn fr-block [] 1048576)
;; this thread's reusable read window (fr-block + 64 bytes), reserved on the thread's first ranged read
(defn fr-win []
  (let [k (rt-scat " vs-fr-win-" (rt-str1 (rt-thread-id)))
        w (rt-var-find k)]
    (if (rt-nil? w)
      (let [nw (mmap/reserve! (+ (fr-block) 64))]
        (if (rt-nil? nw)
          (throw (prog-h-throwable "java.lang.OutOfMemoryError" "file-range: no read window"))
          (rt-var-put-absent! k nw)))
      w)))
;; n bytes of the range's file at pos into w: wasi/pread! LOOPED until all n are in (a pread may return fewer bytes
;; than asked; that is not the end); 0 or an error before n is the file shrinking under the stamp — the named error with
;; :pos/:got. The answer is always exactly n.
(defn fr-pread! [range fd w pos n]
  (loop [got 0]
    (if (< got n)
      (let [r (wasi/pread! fd (+ pos got) (+ w got) (- n got))]
        (if (if (rt-num? r) (< 0 r) false)
          (recur (+ got r))
          (do (wasi/close fd) (fr-throw! (rt-struct-get range 0) (rt-struct-get range 1) (rt-nil) pos got))))
      got)))
;; the bracket's close: the stamp read again from the fd, the fd closed, then a change throws the named error. NO try in
;; the FRRANGE readers: a core try whose body is a closure over the reader's state trips at run time on the minted core
;; (MEASURED on pair 7c b4dc8e93: fr-walk -> RUN-TRIP vs.core/eve-vector-raw, while the same body compiled as user code
;; ran) — every read closes its fd on its own error paths (fr-pread!, this), a throwing step fn leaves its fd open.
(defn fr-restamp-close! [range fd]
  (let [st (file-stamp-of-fd fd)]
    (wasi/close fd)
    (if (= st (rt-struct-get range 1))
      (rt-nil)
      (fr-throw! (rt-struct-get range 0) (rt-struct-get range 1) st (rt-nil) (rt-nil)))))
;; the index of the last \n in w[0, n), or -1
(defn fr-last-nl [w n]
  (loop [i (- n 1)]
    (if (< i 0) -1 (if (= (mmap/u8 (+ w i)) 10) i (recur (- i 1))))))
;; the index just past the next \n in w[i, n), or -1
(defn fr-next-nl [w i n]
  (loop [q i]
    (if (< q n) (if (= (mmap/u8 (+ w q)) 10) (+ q 1) (recur (+ q 1))) -1)))
;; the absolute position just past the first \n at or after pos, capped at e (pos itself when pos >= e)
(defn fr-align [range fd w pos e]
  (loop [p pos]
    (if (< p e)
      (let [got (fr-pread! range fd w p (prog--min--2 (fr-block) (- e p)))
            q (fr-next-nl w 0 got)]
        (if (< q 0) (recur (+ p got)) (prog--min--2 e (+ p q))))
      e)))
;; g over every block's lines of [a, e): (g acc lines) answers the next acc (a reduced one stops the walk, answered
;; as it is); the last line without a \n is handed as a one-line vector
(defn fr-walk-blocks [range fd g init a e]
  (let [w (fr-win)]
    (loop [pos a carry "" acc init]
      (if (< pos e)
        (let [got (fr-pread! range fd w pos (prog--min--2 (fr-block) (- e pos)))
              li (fr-last-nl w got)]
          (if (< li 0)
            (recur (+ pos got) (rt-scat carry (mmap/bytes w got)) acc)
            (let [seg (rt-scat (rt-scat carry (mmap/bytes w (+ li 1))) "x")
                  r (rt-call2 g acc (prog--pop--1 (rt-cs-split seg "\n" 1)))]
              (if (prog-h-reduced? r)
                r
                (recur (+ pos got) (mmap/bytes (+ w (+ li 1)) (- got (+ li 1))) r)))))
        (if (= (rt-strlen carry) 0) acc (rt-call2 g acc (prog--vector--1 carry)))))))
;; g over the range's lines, block by block, inside the stamped bracket; an empty range is its one empty line
(defn fr-walk [range g init]
  (let [size (file-range-size range)
        a (rt-struct-get range 2)
        b (+ a (rt-struct-get range 3))]
    (if (= a b)
      (rt-call2 g init (prog--vector--1 ""))
      (let [e (if (= b size) (prog--max--2 a (fr-tail-end range)) b)]
        (if (< a e)
          (let [fd (fr-open-stamped range)
                r (fr-walk-blocks range fd g init a e)]
            (fr-restamp-close! range fd)
            r)
          init)))))
;; f over each line of a block's lines from acc, stopping at a reduced answer
(defn fr-feed [f acc lines]
  (let [n (rt-vcount lines)]
    (loop [i 0 a acc]
      (if (< i n)
        (let [r (rt-call2 f a (prog--nth--2 lines i))]
          (if (prog-h-reduced? r) r (recur (+ i 1) r)))
        a))))
(defn fr-into [acc lines]
  (let [n (rt-vcount lines)]
    (loop [i 0 a acc] (if (< i n) (recur (+ i 1) (rt-vconj a (prog--nth--2 lines i))) a))))
(defn fr-reduce [f init range]
  (let [r (fr-walk range (fn [acc lines] (fr-feed f acc lines)) init)]
    (if (prog-h-reduced? r) (frame-slot-offset r 0) r)))
;; this thread's chunk window of at least need bytes: one mmap/reserve! per thread per power-of-two size class (>= 1 MiB),
;; registered once by rt-var-put-absent! under its own per-thread, per-class name — never rewritten, never shared
(defn fr-chunk-win [need]
  (let [cap (loop [c 1048576] (if (< c need) (recur (* c 2)) c))
        k (rt-scat (rt-scat " vs-fr-cwin-" (rt-str1 (rt-thread-id))) (rt-scat "-" (rt-str1 cap)))
        w (rt-var-find k)]
    (if (rt-nil? w)
      (let [nw (mmap/reserve! (+ cap 64))]
        (if (rt-nil? nw)
          (throw (prog-h-throwable "java.lang.OutOfMemoryError" "file-range: no chunk window"))
          (rt-var-put-absent! k nw)))
      w)))
;; the end of a sub-range's lines: one terminator (\n or \r\n) stripped, every line before it kept ("" lines too)
(defn fr-lim1 [t n]
  (if (if (< 0 n) (= (rt-str-byte-at t (- n 1)) 10) false)
    (if (if (< 1 n) (= (rt-str-byte-at t (- n 2)) 13) false) (- n 2) (- n 1))
    n))
;; THE RANGE'S LINES (FRRANGE v3): its own bytes, one pread into this thread's chunk window, made one string leaf and
;; answered as a LINE VIEW over it (split-lines' own O(1) view, no line made until read) — memory a chunk's bytes, not
;; the file's. A range ending at the file's end keeps split-lines' trailing-empty drop (line-range-lim); an interior one
;; strips its one terminator only. MEASURED before (v2, the block walk building a vector of strings): 30 us/row.
(defn fr-range-lines [range]
  (let [off (rt-struct-get range 2)
        len (rt-struct-get range 3)]
    (if (= len 0)
      (prog--vector--1 "")
      (let [w (fr-chunk-win len)
            fd (fr-open-stamped range)
            _ (fr-pread! range fd w off len)
            _ (fr-restamp-close! range fd)
            t (mmap/bytes w len)
            n (rt-strlen t)
            lim (if (= (+ off len) (file-range-size range)) (line-range-lim t n) (fr-lim1 t n))]
        (if (if (line-range-leaf? t) (< n 2147483647) false)
          (line-view t 0 n lim)
          (rt-cs-split t "\n" 1))))))
(defn fr-range-count [range]
  (fr-walk range (fn [acc lines] (+ acc (rt-vcount lines))) 0))
(defn fr-range-first [range]
  (let [r (fr-walk range (fn [acc lines] (if (= (rt-vcount lines) 0) acc (prog--reduced--1 (prog--nth--2 lines 0)))) (rt-nil))]
    (if (prog-h-reduced? r) (frame-slot-offset r 0) r)))
;; the bounds of partition-all n over the range's lines: one streaming newline count over [a, e), a cut just past
;; every n-th \n; no line is made
(defn fr-cut-block [w got pos k n acc]
  (loop [i 0 k k acc acc]
    (let [q (loop [p i c k] (if (= c 0) p (if (< p got) (recur (+ p 1) (if (= (mmap/u8 (+ w p)) 10) (- c 1) c)) (- -1 c))))]
      (if (< q 0)
        (prog--vector--2 (- -1 q) acc)
        (recur q n (rt-vconj acc (+ pos q)))))))
(defn fr-partition-bounds [range fd a e n]
  (let [w (fr-win)]
    (loop [pos a k n acc (prog--vector--1 a)]
      (if (< pos e)
        (let [got (fr-pread! range fd w pos (prog--min--2 (fr-block) (- e pos)))
              r (fr-cut-block w got pos k n acc)]
          (recur (+ pos got) (prog--nth--2 r 0) (prog--nth--2 r 1)))
        (if (< (prog--nth--2 acc (- (rt-vcount acc) 1)) e) (rt-vconj acc e) acc)))))
;; (fr-partition-lines range n): partition-all n of the range's lines as newline-aligned sub-ranges, or nil for an
;; empty range (the caller's own walk answers it)
(defn fr-partition-lines [range n]
  (let [size (file-range-size range)
        a (rt-struct-get range 2)
        b (+ a (rt-struct-get range 3))]
    (if (= a b)
      (rt-nil)
      (let [e (if (= b size) (prog--max--2 a (fr-tail-end range)) b)]
        (if (< a e)
          (let [fd (fr-open-stamped range)
                bs (fr-partition-bounds range fd a e n)
                _ (fr-restamp-close! range fd)
                path (rt-struct-get range 0)
                st (rt-struct-get range 1)]
            (loop [i 1 acc (rt-vec0)]
              (if (< i (rt-vcount bs))
                (let [x (prog--nth--2 bs (- i 1)) y (prog--nth--2 bs i)]
                  (recur (+ i 1) (if (< x y) (rt-vconj acc (file-range path st x (- y x))) acc)))
                acc)))
          (rt-vec0))))))
;; the range's bytes as one string, read block by block through the window (asked for only by a string row:
;; str, a regex, count of the text — never by the line rows above)
(defn fr-read-text [range fd a e]
  (let [w (fr-win)]
    (loop [pos a out ""]
      (if (< pos e)
        (let [got (fr-pread! range fd w pos (prog--min--2 (fr-block) (- e pos)))]
          (recur (+ pos got) (rt-scat out (mmap/bytes w got))))
        out))))
