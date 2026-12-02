(ns vs.bench.records-micro5
  "micro5 <file> — a record digest's hex, four ways, timed as micro.vs times its own (`MICRO <op> <n> <ms> <us/op>`):
   vs.toolchain.sha256/hex (32 pair lookups and apply str over the array), the same pairs in one 32-argument str, a
   65,536-entry table of four-digit strings and one 16-argument str, and a leaf with 32 puts. Each answer is checked
   equal to the first. Run as micro.vs is."
  {:vs/lang true}
  (:require [vs.toolchain.sha256 :as h]
            [vs.toolchain.bytes :as b]))

(defn- now [] (System/currentTimeMillis))
(defn- report [op n t0]
  (let [ms (- (now) t0)] (println (str "MICRO " op " " n " " ms " ms " (/ (* 1000.0 ms) n) " us/op"))))

(def ^:private hexd "0123456789abcdef")
(def ^:private pairs
  (let [a (make-array 256)]
    (dotimes [x 256] (aset a x (str (subs hexd (quot x 16) (inc (quot x 16))) (subs hexd (rem x 16) (inc (rem x 16))))))
    a))
(def ^:private quads
  (let [a (make-array 65536)]
    (dotimes [x 65536] (aset a x (str (aget pairs (quot x 256)) (aget pairs (rem x 256)))))
    a))

(defn- bin [s] (let [d (vs.core/rt-crypto-sha256 s)] (if (binary? d) (vs.core/rt-bin-str d) d)))

(defn- hex32 [s]
  (let [d (bin s) p (fn [i] (aget pairs (bit-and (.charCodeAt d i) 255)))]
    (str (p 0) (p 1) (p 2) (p 3) (p 4) (p 5) (p 6) (p 7) (p 8) (p 9) (p 10) (p 11) (p 12) (p 13) (p 14) (p 15)
         (p 16) (p 17) (p 18) (p 19) (p 20) (p 21) (p 22) (p 23) (p 24) (p 25) (p 26) (p 27) (p 28) (p 29) (p 30) (p 31))))

(defn- hex16 [s]
  (let [d (bin s) q (fn [i] (aget quads (+ (* 256 (bit-and (.charCodeAt d i) 255)) (bit-and (.charCodeAt d (+ i 1)) 255))))]
    (str (q 0) (q 2) (q 4) (q 6) (q 8) (q 10) (q 12) (q 14) (q 16) (q 18) (q 20) (q 22) (q 24) (q 26) (q 28) (q 30))))

(defn- hexleaf [s]
  (let [d (bin s) out (b/leaf 64)]
    (loop [i 0] (when (< i 32) (b/put-str out (* 2 i) (aget pairs (bit-and (.charCodeAt d i) 255))) (recur (+ i 1))))
    out))

(defn- bench []
  (let [raw (wasi/path-read (first *command-line-args*)) n 20000 want (h/hex raw)]
    (println (str "MICRO-CHECK " (= want (hex32 raw)) " " (= want (hex16 raw)) " " (= want (hexleaf raw))))
    (let [t (now)] (dotimes [i n] (h/hex raw)) (report "h/hex" n t))
    (let [t (now)] (dotimes [i n] (bin raw)) (report "sha-binary-only" n t))
    (let [t (now)] (dotimes [i n] (hex32 raw)) (report "hex32-str" n t))
    (let [t (now)] (dotimes [i n] (hex16 raw)) (report "hex16-quads" n t))
    (let [t (now)] (dotimes [i n] (hexleaf raw)) (report "hexleaf-puts" n t))
    0))

(System/exit (bench))
