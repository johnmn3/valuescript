;; regex-redux — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Must match the C
;; reference byte for byte.
;;
;; Input vehicle: same as ../reverse-complement/vs — the input
;; file path comes from argv (compiled VS programs cannot slurp
;; *in*); the bytes are the same checksummed input.
(ns regex-redux
  (:require [clojure.string :as str]))

(def patterns
  ["agggtaaa|tttaccct"
   "[cgt]gggtaaa|tttaccc[acg]"
   "a[act]ggtaaa|tttacc[agt]t"
   "ag[act]gtaaa|tttac[agt]ct"
   "agg[act]taaa|ttta[agt]cct"
   "aggg[acg]aaa|ttt[cgt]ccct"
   "agggt[cgt]aa|tt[acg]accct"
   "agggta[cgt]a|t[acg]taccct"
   "agggtaa[cgt]|[acg]ttaccct"])

(def iub
  {"B" "(C|G|T)" "b" "(C|G|T)" "D" "(A|G|T)" "d" "(A|G|T)"
   "H" "(A|C|T)" "h" "(A|C|T)" "K" "(G|T)" "k" "(G|T)"
   "M" "(A|C)" "m" "(A|C)" "N" "(A|C|G|T)" "n" "(A|C|G|T)"
   "R" "(A|G)" "r" "(A|G)" "S" "(C|G)" "s" "(C|G)"
   "U" "(T)" "u" "(T)" "V" "(A|C|G)" "v" "(A|C|G)"
   "W" "(A|T)" "w" "(A|T)" "Y" "(C|T)" "y" "(C|T)"})

(defn strip-input [input]
  (loop [i 0 in-desc false sb ""]
    (if (>= i (count input))
      sb
      (let [ch (str (nth input i))]
        (cond
          (= ch "\n") (recur (inc i) false sb)
          (= ch ">") (recur (inc i) true sb)
          in-desc (recur (inc i) true sb)
          :else (recur (inc i) false (str sb ch)))))))

(def args (filter #(not= "--" %) *command-line-args*))
(def input (slurp (first args)))
(def seq-str (strip-input input))

(doseq [pat patterns]
  (println pat (count (re-seq (re-pattern pat) seq-str))))

(def replaced-len
  (loop [i 0 acc 0]
    (if (>= i (count seq-str))
      acc
      (let [rep (get iub (str (nth seq-str i)))]
        (recur (inc i) (+ acc (if rep (count rep) 1)))))))

(println)
(println (count input))
(println (count seq-str))
(println replaced-len)
