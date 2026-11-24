;; line_skip.vs — stream 2: the LineRange chunk cutter's byte loop (core.vs prog-h-line-skip) as a user defn, untyped
;; (core's spelling today) against its operands cast to long, each cutting v500k's 25 chunks of 20,000 lines; ms. The
;; cutter took 11.85-11.93 s of a 13 s fold on probe pair 7 (probes/s2/lr_cost.vs).
(ns line-skip)
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn skip-untyped [leaf p hi n]
  (let [base (+ (vs.core/rt-addr leaf) 24)]
    (loop [q p k 0]
      (if (< k n)
        (if (< q hi) (recur (+ q 1) (if (= (mmap/u8 (+ base q)) 10) (+ k 1) k)) (+ hi 1))
        q))))
(defn skip-long [leaf p0 hi0 n0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24)) hi (long hi0) n (long n0)]
    (loop [q (long p0) k 0]
      (if (< k n)
        (if (< q hi) (recur (+ q 1) (if (= (mmap/u8 (+ base q)) 10) (+ k 1) k)) (+ hi 1))
        q))))
(defn cut [f text n]
  (let [hi (count text)]
    (loop [p 0 c 0] (if (< p hi) (recur (f text p hi n) (inc c)) c))))
(def text (slurp file))
(doseq [[label f] [["untyped" skip-untyped] ["long" skip-long] ["untyped" skip-untyped] ["long" skip-long]]]
  (let [t0 (System/nanoTime) c (cut f text 20000)]
    (println label "chunks" c "ms" (quot (- (System/nanoTime) t0) 1000000))))
