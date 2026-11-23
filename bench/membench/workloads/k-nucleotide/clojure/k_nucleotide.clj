;; k-nucleotide — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Must match the C
;; reference byte for byte (sort: count desc, ties frame asc).
;;
;; Run: clojure -M k_nucleotide.clj < input

(ns k-nucleotide
    (:require [clojure.string :as str]))

(defn extract-three [input]
      (loop [xs (str/split input #"\n") in-three false sb (StringBuilder.)]
            (if (empty? xs)
                (str sb)
                (let [line (first xs)]
                     (if (str/starts-with? line ">")
                         (recur (rest xs) (str/starts-with? line ">THREE") sb)
                         (do (when in-three (.append sb (str/upper-case line)))
                             (recur (rest xs) in-three sb)))))))

(defn print-table [seq-str k]
      (let [freq (frequencies (map (fn [i] (subs seq-str i (+ i k)))
                                   (range (inc (- (count seq-str) k)))))
            total (double (inc (- (count seq-str) k)))
            entries (sort-by (fn [[frame cnt]] [(- cnt) frame]) freq)]
           (doseq [[frame cnt] entries]
                  (println (format "%s %d %.3f" frame cnt (/ (* cnt 100.0) total))))
           (println)))

(defn count-frame [seq-str frame]
      (let [k (count frame)]
           (count (filter (fn [i] (= frame (subs seq-str i (+ i k))))
                          (range (inc (- (count seq-str) k)))))))

(defn -main [& _]
      (let [seq-str (extract-three (slurp *in*))]
           (print-table seq-str 1)
           (print-table seq-str 2)
           (doseq [frame ["GGT" "GGTA" "GGTATT" "GGTATTTTAATT" "GGTATTTTAATTTATAGT"]]
                  (println (str (count-frame seq-str frame) "\t" frame)))))

(-main)
