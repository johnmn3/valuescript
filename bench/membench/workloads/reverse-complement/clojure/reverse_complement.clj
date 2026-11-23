;; reverse-complement — Benchmarks Game task, from the published
;; spec. Lane C Track 1 port. Variant: rules-faithful. Must match
;; the C reference (../c/reverse-complement.c) byte for byte on the
;; same input.
;;
;; Run: clojure -M reverse_complement.clj < input

(ns reverse-complement
    (:require [clojure.string :as str]))

(def comp-map
     (into {}
           (mapcat (fn [[from to]]
                       [[from to] [(Character/toLowerCase from) to]]))
           {\A \T \B \V \C \G \D \H \H \D \K \M \M \K \N \N
            \R \Y \S \S \T \A \U \A \V \B \W \W \Y \R}))

(defn revcomp [seq-str]
  ;; straightforward: complement the reversed sequence, wrap at 60
      (let [rc (apply str (map (fn [c] (comp-map c c)) (reverse seq-str)))]
           (loop [i 0 out []]
                 (if (< i (count rc))
                     (recur (+ i 60) (conj out (subs rc i (min (count rc) (+ i 60)))))
                     out))))

(defn -main [& _]
      (let [input (slurp *in*)
            lines (str/split input #"\n")
            sb (StringBuilder.)]
           (loop [xs lines header nil seq-acc (StringBuilder.)]
                 (if (empty? xs)
                     (do (when header
                               (.append sb (str header)) (.append sb "\n")
                               (doseq [l (revcomp (str seq-acc))]
                                      (.append sb (str l)) (.append sb "\n")))
                         (print (str sb)) (flush))
                     (let [line (first xs)]
                          (if (str/starts-with? line ">")
                              (do (when header
                                        (.append sb (str header)) (.append sb "\n")
                                        (doseq [l (revcomp (str seq-acc))]
                                               (.append sb (str l)) (.append sb "\n")))
                                  (recur (rest xs) line (StringBuilder.)))
                              (do (.append seq-acc (str line))
                                  (recur (rest xs) header seq-acc))))))))

(-main)
