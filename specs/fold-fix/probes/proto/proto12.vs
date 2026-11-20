;; proto12 — where the byte row's time goes. MEASURED in proto11's compiled code (pair 1f029f78, wasm2wat of
;; proto11/parse-only-b): the four inner loops are inline on i64 locals with no call on their hot paths, and the OUTER
;; loop calls leg:r.so (a scope opened) every iteration and leg:r.cy / leg:r.sc at its recur; (- tv) is a call of
;; num-sub/1. Three spellings of the same row (scan to ;, the tenths, the newline), the values summed, no table.
(ns proto12)
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))
(def text (wasi/path-read file))
(def nb (vs.core/rt-text-bytes text))
;; A: proto11's P7b — a let of four loops inside the row loop
(defn row-a [leaf hi0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long hi0)]
    (loop [p 0 acc 0]
      (if (< p hi)
        (let [sc (loop [q p] (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))))
              d (if (= (mmap/u8 (+ base (inc sc))) 45) (+ sc 2) (inc sc))
              dot (loop [q d] (if (= (mmap/u8 (+ base q)) 46) q (recur (inc q))))
              ip (loop [q d a 0] (if (< q dot) (recur (inc q) (+ (* a 10) (- (mmap/u8 (+ base q)) 48))) a))
              tv (+ (* ip 10) (- (mmap/u8 (+ base (inc dot))) 48))
              t (if (= d (inc sc)) tv (- tv))
              le (loop [q (+ dot 2)] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))]
          (recur (inc le) (+ acc t)))
        acc))))
(def ta (System/nanoTime))
(def ra (row-a text nb))
(println "R-A a let of four loops in the row loop, (- tv): ms" (ms ta) "sum" ra)
;; B: A with (- 0 tv)
(defn row-b [leaf hi0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long hi0)]
    (loop [p 0 acc 0]
      (if (< p hi)
        (let [sc (loop [q p] (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))))
              d (if (= (mmap/u8 (+ base (inc sc))) 45) (+ sc 2) (inc sc))
              dot (loop [q d] (if (= (mmap/u8 (+ base q)) 46) q (recur (inc q))))
              ip (loop [q d a 0] (if (< q dot) (recur (inc q) (+ (* a 10) (- (mmap/u8 (+ base q)) 48))) a))
              tv (+ (* ip 10) (- (mmap/u8 (+ base (inc dot))) 48))
              t (if (= d (inc sc)) tv (- 0 tv))
              le (loop [q (+ dot 2)] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))]
          (recur (inc le) (+ acc t)))
        acc))))
(def tb (System/nanoTime))
(def rb (row-b text nb))
(println "R-B the same with (- 0 tv): ms" (ms tb) "sum" rb "equal" (= ra rb))
;; C: one flat loop, a state a byte: 0 in the name, 1 in the number; no let, no inner loop
(defn row-c [leaf hi0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long hi0)]
    (loop [p 0 st 0 v 0 neg 0 acc 0]
      (if (< p hi)
        (if (= st 0)
          (if (= (mmap/u8 (+ base p)) 59)
            (recur (inc p) 1 0 0 acc)
            (recur (inc p) 0 0 0 acc))
          (if (= (mmap/u8 (+ base p)) 10)
            (recur (inc p) 0 0 0 (+ acc (if (= neg 1) (- 0 v) v)))
            (if (= (mmap/u8 (+ base p)) 45)
              (recur (inc p) 1 v 1 acc)
              (if (= (mmap/u8 (+ base p)) 46)
                (recur (inc p) 1 v neg acc)
                (recur (inc p) 1 (+ (* v 10) (- (mmap/u8 (+ base p)) 48)) neg acc)))))
        acc))))
(def tc (System/nanoTime))
(def rc (row-c text nb))
(println "R-C one flat loop, a state a byte: ms" (ms tc) "sum" rc "equal" (= ra rc))
;; D: the row loop's let, the inner loops replaced by helper defns (one call each)
(defn find-b [base q c] (let [b (long base) c2 (long c)] (loop [k (long q)] (if (= (mmap/u8 (+ b k)) c2) k (recur (inc k))))))
(defn row-d [leaf hi0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long hi0)]
    (loop [p 0 acc 0]
      (if (< p hi)
        (let [sc (long (find-b base p 59))
              d (if (= (mmap/u8 (+ base (inc sc))) 45) (+ sc 2) (inc sc))
              dot (long (find-b base d 46))
              ip (loop [q d a 0] (if (< q dot) (recur (inc q) (+ (* a 10) (- (mmap/u8 (+ base q)) 48))) a))
              tv (+ (* ip 10) (- (mmap/u8 (+ base (inc dot))) 48))
              t (if (= d (inc sc)) tv (- 0 tv))]
          (recur (+ dot 3) (+ acc t)))
        acc))))
(def td (System/nanoTime))
(def rd (row-d text nb))
(println "R-D the scans as helper defns: ms" (ms td) "sum" rd "equal" (= ra rd))
