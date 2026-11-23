;; pidigits — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Exact digits.
;; Row algorithm: Machin in scaled integer arithmetic (see
;; ../c/pidigits.c).
;;
;; Run: clojure -M pidigits.clj [digits]

(ns pidigits (:require [clojure.string :as str]))

(defn pow10 [e]
      (loop [s 1N i 0] (if (< i e) (recur (* s 10N) (inc i)) s)))

(defn arctan-inv [scale x]
      (let [x2 (* x x)]
           (loop [term (quot scale x) sum 0N k 1 negate false]
                 (if (zero? term)
                     sum
                     (recur (quot term x2)
                            (if negate (- sum (quot term k)) (+ sum (quot term k)))
                            (+ k 2)
                            (not negate))))))

(defn -main [& args]
      (let [digits (if (seq args) (Integer/parseInt (first args)) 1000)
            guard 15
            scale (pow10 (+ digits guard -1))
            pi (- (* 16N (arctan-inv scale 5))
                  (* 4N (arctan-inv scale 239)))
            s (str (quot pi (pow10 guard)))]
           (doseq [i (range 0 digits 10)]
                  (let [take (min 10 (- digits i))
                        chunk (subs s i (+ i take))]
                       (println (str chunk
                                     (str/join (repeat (- 10 take) " "))
                                     "\t:" (+ i take)))))))

(apply -main *command-line-args*)
