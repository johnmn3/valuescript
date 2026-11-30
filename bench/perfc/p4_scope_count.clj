(ns perfc.p4-scope-count (:require [vs.memstat :as ms]))
;; P4 (wave 8), step 1: what each of the four M1 rows allocates and counts per operation. args: <n>
;; Reads the allocator's claims (vs.memstat/allocator, field 1) and THE TALLY's counters (vs.memstat/tally,
;; VS_TALLY_STATS=1: holds · drops · zeros · taken · freed · ovf · unheld · lostfree · unknown · made · forgot · flushes)
;; before and after each row; prints the per-operation deltas. The rows are prim_rows.clj's, verbatim.
(defn f1 [x] (+ x 3))
(defn apply-f [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc)))
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defn closure-call [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc))))
(defn hof-call [n] (apply-f f1 n))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn kw-lookup [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc))))
;; the same rows with every number below 65,536 (no boxed long anywhere: i, the answer and acc stay immediates)
(defn closure-small [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (g (bit-and i 1023))) 4095)) acc))))
(defn hof-small [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (f1 (bit-and i 1023))) 4095)) acc)))
(defn hof-small2 [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (g (bit-and i 1023))) 4095)) acc)))
(defn protocol-small [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (pm t (bit-and i 1023))) 4095)) acc))))
(defn kw-small [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (:b m)) 4095)) acc))))

(defn snap []
  (let [a (ms/allocator)
        c (:counters (ms/tally))]
    [(nth a 1) (nth c 0) (nth c 1) (nth c 2) (nth c 4) (nth c 7) (nth c 11)]))
(defn per [d n] (/ (double (long (* 100 (/ (double d) n)))) 100.0))
(defn row [nm n g]
  (let [a (snap)
        t0 (System/nanoTime)
        r (g)
        t1 (System/nanoTime)
        b (snap)
        d (mapv - b a)]
    (println nm "ns/op" (per (- t1 t0) n) "claims" (per (nth d 0) n) "holds" (per (nth d 1) n) "drops" (per (nth d 2) n)
             "zeros" (per (nth d 3) n) "freed" (per (nth d 4) n) "lostfree" (per (nth d 5) n) "flushes" (per (nth d 6) n)
             "=" r)))
(let [n (parse-long (first *command-line-args*))]
  (row "closure-call" n #(closure-call n 7))
  (row "hof-call" n #(hof-call n))
  (row "protocol-mono" n #(protocol-mono n))
  (row "kw-lookup" n #(kw-lookup n))
  (row "closure-small" n #(closure-small n 7))
  (row "hof-small" n #(hof-small n))
  (row "hof-small2" n #(hof-small2 f1 n))
  (row "protocol-small" n #(protocol-small n))
  (row "kw-small" n #(kw-small n)))
