;; k-nucleotide — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Must match the C
;; reference byte for byte (sort: count desc, ties frame asc).
;;
;; Input vehicle: same as ../reverse-complement/vs — the input
;; file path comes from argv (compiled VS programs cannot slurp
;; *in*); the bytes are the same checksummed input.
(ns k-nucleotide
  (:require [clojure.string :as str]))

(defn fmt3
  ;; Format a non-negative double with exactly 3 decimals, by
  ;; rounding to thousandths (halves round up) and assembling the
  ;; string from the scaled integer — deterministic across hosts.
  [x]
  (let [scaled (Math/round (* x 1000.0))
        whole (quot scaled 1000)
        frac (rem scaled 1000)
        fs (str frac)]
    (str whole "." (subs "000" 0 (- 3 (count fs))) fs)))

(defn print-table [seq-str k]
  (let [n (count seq-str)
        total (double (- n k -1))
        freq (loop [i 0 m {}]
               (if (<= (+ i k) n)
                 (let [frame (subs seq-str i (+ i k))]
                   (recur (inc i) (assoc m frame (inc (get m frame 0)))))
                 m))
        entries (sort-by (fn [e] [(- (second e)) (first e)]) freq)]
    (doseq [e entries]
      (println (str (first e) " " (second e) " "
                    (fmt3 (/ (* (second e) 100.0) total)))))
    (println)))

(defn count-frame [seq-str frame]
  (let [n (count seq-str)
        k (count frame)]
    (loop [i 0 cnt 0]
      (if (<= (+ i k) n)
        (recur (inc i) (if (= frame (subs seq-str i (+ i k))) (inc cnt) cnt))
        cnt))))

(def args (filter #(not= "--" %) *command-line-args*))
(def input (slurp (first args)))
(def three
  (loop [xs (str/split input #"\n") in-three false sb ""]
    (if (empty? xs)
      sb
      (let [line (first xs)]
        (if (str/starts-with? line ">")
          (recur (rest xs) (str/starts-with? line ">THREE") sb)
          (recur (rest xs) in-three
                 (if in-three (str sb (str/upper-case line)) sb)))))))

(print-table three 1)
(print-table three 2)
(doseq [frame ["GGT" "GGTA" "GGTATT" "GGTATTTTAATT" "GGTATTTTAATTTATAGT"]]
  (println (str (count-frame three frame) "\t" frame)))
