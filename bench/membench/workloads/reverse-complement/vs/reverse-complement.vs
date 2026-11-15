;; reverse-complement — Benchmarks Game task, from the published
;; spec. Lane C Track 1 port. Variant: rules-faithful. Must match
;; the C reference (../c/reverse-complement.c) byte for byte on the
;; same input bytes.
;;
;; VEHICLE NOTE (probed 2026-10-25): a compiled VS program cannot
;; slurp *in* (RUN-TRIP in vs.interop/-slurp) — so this port takes
;; the input FILE PATH as its argument and slurps the file. The
;; wasmtime host reads a preopen-relative path (--dir .::/); the
;; Node mesh host reads an absolute host path. The bytes are the
;; same checksummed input every other port reads from stdin.
(ns reverse-complement
  (:require [clojure.string :as str]))

(def comp-map
  {"A" "T" "a" "T" "B" "V" "b" "V" "C" "G" "c" "G" "D" "H" "d" "H"
   "H" "D" "h" "D" "K" "M" "k" "M" "M" "K" "m" "K" "N" "N" "n" "N"
   "R" "Y" "r" "Y" "S" "S" "s" "S" "T" "A" "t" "A" "U" "A" "u" "A"
   "V" "B" "v" "B" "W" "W" "w" "W" "Y" "R" "y" "R"})

(defn chars-of
  ;; The section string as a vector of one-char strings, via nth+str
  ;; so the element type is a string regardless of how nth presents
  ;; a character.
  [s]
  (loop [i 0 v []]
    (if (< i (count s))
      (recur (inc i) (conj v (str (nth s i))))
      v)))

(defn print-section [header seq-str]
  (println header)
  (let [chars (chars-of seq-str)
        total (count chars)]
    (loop [i total]
      (when (> i 0)
        (let [take (min i 60)
              line (loop [j 0 sb ""]
                     (if (< j take)
                       (let [ch (nth chars (- i 1 j))]
                         (recur (inc j) (str sb (get comp-map ch ch))))
                       sb))]
          (println line)
          (recur (- i take)))))))

(def args (filter #(not= "--" %) *command-line-args*))
(def input (slurp (first args)))
(def lines (str/split input #"\n"))

(loop [xs lines header nil seq-parts []]
  (if (empty? xs)
    (when header
      (print-section header (apply str seq-parts)))
    (let [line (first xs)]
      (if (str/starts-with? line ">")
        (do (when header
              (print-section header (apply str seq-parts)))
            (recur (rest xs) line []))
        (recur (rest xs) header (conj seq-parts line))))))
