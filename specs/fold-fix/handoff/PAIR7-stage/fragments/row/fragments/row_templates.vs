;; ── ROW TEMPLATES (the ROW lane's arm R, 2026-11-14) ─────────────────────────────────────────────────────────────────
;; The helper defs arm R clones into a unit it rewrites, as quoted forms. The bodies are the hand prototype's
;; (specs/fold-fix/probes/vanilla_target.vs, measured on pair 6: the row loop 2.8 µs/row with the table hit inline,
;; the byte-loop line scan 21 ms per 500,000 lines) with ONLY these changes: the names are __row-*; the user's chunk
;; fn appears as the placeholder symbol __row-cfn__ (f6-row-clone substitutes the site's own symbol); the windows
;; pool and the refused-chunk census are __row-windows / __row-refused. No body line differs otherwise — the
;; no-call property of __row-fold (only mmap/u8, mmap/i64, mmap/i64!, bit ops and long arithmetic; negation the
;; binary (- 0 tv)) is the prototype's, kept byte-for-byte.
(def f6-row-tpl-skip
  (quote (defn __row-skip [leaf p0 hi0 n0]
           (let [base (long (+ (vs.core/rt-addr leaf) 24))
                 hi (long hi0)
                 n (long n0)]
             (loop [q (long p0) k 0]
               (if (< k n)
                 (if (< q hi)
                   (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k))
                   hi)
                 q))))))
(def f6-row-tpl-fold
  (quote (defn __row-fold [leaf lo0 hi0 w0]
           (let [base (long (+ (vs.core/rt-addr leaf) 24))
                 hi (long hi0)
                 w (long w0)]
             (loop [p (long lo0) ents 0]
               (if (< p hi)
                 (let [sh (loop [q p a 0]
                            (if (< q hi)
                              (if (= (mmap/u8 (+ base q)) 59)
                                (+ (bit-shift-left q 28) a)
                                (if (= (mmap/u8 (+ base q)) 10)
                                  -1
                                  (recur (inc q) (bit-and (+ (- (bit-shift-left a 5) a) (mmap/u8 (+ base q))) 268435455))))
                              -1))]
                   (if (< sh 0)
                     -1
                     (let [sc (bit-shift-right sh 28)
                           h (bit-and sh 268435455)
                           d (if (= (mmap/u8 (+ base (inc sc))) 45) (+ sc 2) (inc sc))
                           dot (loop [q d]
                                 (if (< q hi)
                                   (if (= (mmap/u8 (+ base q)) 46)
                                     q
                                     (if (< (mmap/u8 (+ base q)) 48)
                                       -1
                                       (if (< 57 (mmap/u8 (+ base q))) -1 (recur (inc q)))))
                                   -1))]
                       (if (if (< dot 0) true (if (= dot d) true (< 15 (- dot d))))
                         -1
                         (let [ip (loop [q d a 0] (if (< q dot) (recur (inc q) (+ (* a 10) (- (mmap/u8 (+ base q)) 48))) a))
                               f (if (< (inc dot) hi) (- (mmap/u8 (+ base (inc dot))) 48) -1)
                               le (if (< (+ dot 2) hi)
                                    (if (= (mmap/u8 (+ base (+ dot 2))) 10)
                                      (+ dot 2)
                                      (if (= (mmap/u8 (+ base (+ dot 2))) 13)
                                        (if (< (+ dot 3) hi) (if (= (mmap/u8 (+ base (+ dot 3))) 10) (+ dot 3) -1) -1)
                                        -1))
                                    (+ dot 2))]
                           (if (if (< f 0) true (if (< 9 f) true (< le 0)))
                             -1
                             (let [tv (+ (* ip 10) f)
                                   t (if (= d (inc sc)) tv (- 0 tv))
                                   klen (- sc p)
                                   i (loop [i (bit-and h 4095)]
                                       (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 48))) 0)
                                         i
                                         (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 16))) h)
                                           (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 8))) klen)
                                             (if (= 1 (loop [k 0]
                                                        (if (< k klen)
                                                          (if (= (mmap/u8 (+ base (+ (mmap/i64 (+ w (bit-shift-left i 6))) k)))
                                                                 (mmap/u8 (+ base (+ p k))))
                                                            (recur (inc k))
                                                            0)
                                                          1)))
                                               i
                                               (recur (bit-and (inc i) 4095)))
                                             (recur (bit-and (inc i) 4095)))
                                           (recur (bit-and (inc i) 4095)))))
                                   s (+ w (bit-shift-left i 6))]
                               (if (= (mmap/i64 (+ s 48)) 0)
                                 (if (< ents 2047)
                                   (do (mmap/i64! (+ w (+ 262144 (bit-shift-left ents 3))) i)
                                       (mmap/i64! (+ w 278528) (inc ents))
                                       (mmap/i64! s p)
                                       (mmap/i64! (+ s 8) klen)
                                       (mmap/i64! (+ s 16) h)
                                       (mmap/i64! (+ s 24) t)
                                       (mmap/i64! (+ s 32) t)
                                       (mmap/i64! (+ s 40) t)
                                       (mmap/i64! (+ s 48) 1)
                                       (recur (inc le) (inc ents)))
                                   -1)
                                 (do (if (< t (mmap/i64 (+ s 24))) (mmap/i64! (+ s 24) t) nil)
                                     (mmap/i64! (+ s 32) (+ (mmap/i64 (+ s 32)) t))
                                     (if (< (mmap/i64 (+ s 40)) t) (mmap/i64! (+ s 40) t) nil)
                                     (mmap/i64! (+ s 48) (inc (mmap/i64 (+ s 48))))
                                     (recur (inc le) ents))))))))))
                 ents))))))
(def f6-row-tpl-table-map
  (quote (defn __row-table-map [leaf w]
           (let [n (mmap/i64 (+ w 278528))]
             (loop [k 0 m (transient {})]
               (if (< k n)
                 (let [s (+ w (* 64 (mmap/i64 (+ w (+ 262144 (* k 8))))))
                       ks (mmap/i64 s)
                       m2 (assoc! m
                                  (vs.core/bw-view leaf ks (+ ks (mmap/i64 (+ s 8))))
                                  [(mmap/i64 (+ s 24)) (mmap/i64 (+ s 32)) (mmap/i64 (+ s 40)) (mmap/i64 (+ s 48))])]
                   (mmap/i64! (+ s 48) 0)
                   (recur (inc k) m2))
                 (do (mmap/i64! (+ w 278528) 0)
                     (persistent! m))))))))
(def f6-row-tpl-clear
  (quote (defn __row-clear [w]
           (let [n (mmap/i64 (+ w 278528))]
             (loop [k 0]
               (if (< k n)
                 (do (mmap/i64! (+ (+ w (* 64 (mmap/i64 (+ w (+ 262144 (* k 8)))))) 48) 0)
                     (recur (inc k)))
                 (mmap/i64! (+ w 278528) 0)))))))
(def f6-row-tpl-windows (quote (def __row-windows (atom []))))
(def f6-row-tpl-refused (quote (def __row-refused (atom 0))))
(def f6-row-tpl-take-window
  (quote (defn __row-take-window []
           (loop []
             (let [v (deref __row-windows)]
               (if (= 0 (count v))
                 (mmap/reserve! 278536)
                 (if (compare-and-set! __row-windows v (pop v))
                   (peek v)
                   (recur))))))))
(def f6-row-tpl-chunk
  (quote (defn __row-chunk [leaf lo hi]
           (let [w (__row-take-window)
                 n (__row-fold leaf lo hi w)
                 m (if (< n 0)
                     (do (__row-clear w) (swap! __row-refused inc) (__row-cfn__ (vs.core/line-range leaf lo hi hi)))
                     (__row-table-map leaf w))]
             (swap! __row-windows conj w)
             m))))
