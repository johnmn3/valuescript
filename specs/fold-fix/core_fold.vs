;; ══ THE FOLD'S LINE SOURCE (the direct fold walk — analyzer.vs F6 DIRECT, arm A') ════════════════════════════════════
;; A fold site written (reduce rf init (pmap chunk-fn (partition-all n lines))), lines the split-lines of a text, is
;; handed its chunks as LineRanges over the text's ONE leaf instead of vectors of line strings: no line is made on the
;; caller, each worker walks its own byte range (the aggregation loop's line arm, macros.vs -agg-loop; F1's arm 1), and
;; the chunks are exactly partition-all's — n lines each, the last one shorter — so the site answers what it answered.
;; [leaf lo hi lim] of a LineRange, nil for anything else: the line arm's door (rt-window-parts' pattern)
(defn prog-h-line-parts [s]
  (if (line-range? s)
    (prog--vector--4 (rt-struct-get s 0) (rt-struct-get s 1) (rt-struct-get s 2) (rt-struct-get s 3))
    (rt-nil)))
;; lr's lines n at a time, each chunk a LineRange over the same leaf. A chunk's lines are lr's own: its hi and lim are
;; the byte past its last line's \n (never past lr's), so the line rule ends each line where lr's walk ends it — the \r
;; before a \n left out, a last line with no \n ending at hi — and the chunk's walk stops at the next chunk's start.
;; prog-h-line-skip: the start of the line n lines past the line that starts at p — one past its n-th \n at or after
;; p, or hi + 1 when the text ends first (line-range-eol's rule: a line ends at the first \n at or past its start
;; before hi, else at hi, and the next starts one past it). A byte loop over the leaf's own bytes (a STRING_LEAF's at
;; +24, rt-scan16's read): MEASURED on pair 23818e80 (2026-11-14, 500,000 lines), the first body asked
;; line-range-eol once a line and cut the chunks in 1,849 ms on the caller; the same count by a byte loop took 22 ms.
(defn prog-h-line-skip [leaf p hi n]
  (let [base (+ (rt-addr leaf) 24)]
    (loop [q p k 0]
      (if (< k n)
        (if (< q hi)
          (recur (+ q 1) (if (= (mmap/u8 (+ base q)) 10) (+ k 1) k))
          (+ hi 1))
        q))))
(defn prog-h-line-chunks [lr n]
  (let [leaf (rt-struct-get lr 0)
        hi (rt-struct-get lr 2)
        lim (rt-struct-get lr 3)]
    (loop [p (rt-struct-get lr 1) acc (rt-vec0)]
      (if (< p lim)
        (let [e (prog-h-line-skip leaf p hi n)]
          (recur e (rt-vconj acc (line-range leaf p (prog--min--2 e hi) (prog--min--2 e lim)))))
        acc))))
;; the n-line chunks of the text t's lines, or nil — t is not a flat string leaf of 1 to 2^31 - 1 bytes (a rope, "", a
;; non-string), or n reads as no positive count: the site then runs its own form. n is read by partition-all's own
;; rule (prog-h-lzcount, prog--partition-all--3's first line), so the chunks are partition-all's for every n it takes —
;; a parsed long, a boxed one — and an n it refuses is refused here with its exception. A deferred text (slurp's
;; answer for a regular file, W7) is materialised once through its cell, stamp-checked, as a string row would read it.
(defn prog-h-fold-line-chunks [t n]
  (let [k (prog-h-lzcount n)]
    (if (< 0 k)
      (let [s (if (deferred-text? t) (materialise-text! t) t)]
        (if (line-range-leaf? s)
          (let [len (rt-strlen s)]
            (if (if (< 0 len) (< len 2147483647) false)
              (prog-h-line-chunks (line-range s 0 len (line-range-lim s len)) k)
              (rt-nil)))
          (rt-nil)))
      (rt-nil))))
;; is s a realized, counted source whose partitions the engine may take whole (a vector, a line view): a lazy seq keeps
;; pmap's own window, so a fold over one stays as written
(defn prog-h-fold-counted? [s]
  (if (rt-vec? s) true (line-view? s)))
;; THE SITE'S ENGINE (2026-11-14): (reduce rf init (pmap chunk-fn chunks)) with every unit under the engine's protocol —
;; an exception or a deopt captured by its unit, the W12 runner when the cache is armed — and REDUCE's own combine
;; instead of fold's: every partial is handed to rf as the value it is (a reduced one too: to a reduce it is an
;; element), and an rf answer that is reduced stops the walk there and is unwrapped. So the answer is the written
;; form's for any rf and any chunk-fn, with no algebra and no reduced-freedom assumed of either (the walk's own veto
;; of a defn that names `reduced` is then a cost decision, not a correctness one).
;; THE SCHEDULE IS pmap's OWN (prog--thread-pmap--2 over the slices: its chunking, its W + 2 futures in flight, its
;; in-order join), walked lazily: a partial reaches rf the moment its unit is joined, so rf runs on the caller while
;; the later units run on the workers, as in the written form. The first body joined EVERY unit
;; (prog--thread-pmap-chunks--2: one future a slice, all spawned, all joined) and only then ran rf over the partials.
;; MEASURED 2026-11-14 on pair 1f029f78, main's vanilla_1brc.vs, 500,000 rows in 25 chunks of 20,000, 4 workers
;; (probes/sched_probe.vs, sched2_probe.vs; the ladder of the same hour): that body's units 1,589 ms and its 25
;; merges 652 ms one after the other — 2,256 and 2,273 ms, and 2,538 / 2,587 in the ladder's own processes against
;; 1,762 / 1,865 for the form as written; the partials merged as each unit joins, 1,830 to 2,118 ms against
;; 1,937 to 2,275 for the written form in the same process. At two chunks the two bodies read the same.
(defn prog-h-fold-site [rf slice-fn slices init rerun]
  (let [unit (fn [slice]
               (try
                 [0 (slice-fn slice)]
                 (catch :default e
                   (if (rt-ident? (-c2-get3 (if (rt-map? e) (-c2-get3 e :data (rt-nil)) (rt-nil))
                                            :vs.fold/deopt
                                            (rt-nil))
                                  prog-h-fold-deopt-mark)
                     [2 (rt-nil)]
                     [1 e]))))
        runner (if (rt-nil? (deref prog-h-fold-cache))
                 unit
                 (fn [slice]
                   (let [k (prog-h-fold-slice-key slice-fn slice)]
                     (if (rt-nil? k)
                       (unit slice)
                       (let [hit (prog--get--2 (deref prog-h-fold-cache) k)]
                         (if (rt-nil? hit)
                           (let [u (unit slice)]
                             (if (= (prog--nth--2 u 0) 0)
                               (prog--swap!--2 prog-h-fold-cache
                                               (fn [m] (prog--assoc--3 m k (prog--nth--2 u 1)))))
                             u)
                           [0 hit]))))))]
    (loop [us (prog--seq (prog--thread-pmap--2 runner slices))
           acc init]
      (if (rt-nil? us)
        acc
        (let [u (prog--first us)
              code (prog--nth--2 u 0)]
          (if (= code 2)
            (rerun)
            (if (= code 1)
              (throw (prog--nth--2 u 1))
              (let [r (rt-call2 rf acc (prog--nth--2 u 1))]
                (if (prog-h-reduced? r)
                  (frame-slot-offset r 0)
                  (recur (prog--next us) r))))))))))

