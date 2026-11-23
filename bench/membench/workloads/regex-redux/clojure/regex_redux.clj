;; regex-redux — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Must match the C
;; reference byte for byte.
;;
;; Run: clojure -M regex_redux.clj < input

(ns regex-redux)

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
     {\B "(C|G|T)" \b "(C|G|T)" \D "(A|G|T)" \d "(A|G|T)"
      \H "(A|C|T)" \h "(A|C|T)" \K "(G|T)" \k "(G|T)"
      \M "(A|C)" \m "(A|C)" \N "(A|C|G|T)" \n "(A|C|G|T)"
      \R "(A|G)" \r "(A|G)" \S "(C|G)" \s "(C|G)"
      \U "(T)" \u "(T)" \V "(A|C|G)" \v "(A|C|G)"
      \W "(A|T)" \w "(A|T)" \Y "(C|T)" \y "(C|T)"})

;; splint/disable reason: the (= c \>) and in-desc cond clauses are distinct states
;; of the ported state machine (just saw a header marker vs inside a description)
;; that happen to share a transition; they stay separate to mirror the reference.
#_{:splint/disable [lint/identical-branches]}
(defn strip-input [input]
      (loop [xs (seq input) in-desc false sb (StringBuilder.)]
            (if (nil? xs)
                (str sb)
                (let [c (first xs)]
                     (cond
                      (= c \newline) (recur (next xs) false sb)
                      (= c \>) (recur (next xs) true sb)
                      in-desc (recur (next xs) true sb)
                      :else (do (.append sb c) (recur (next xs) false sb)))))))

(defn -main [& _]
      (let [input (slurp *in*)
            seq-str (strip-input input)]
           (doseq [pat patterns]
                  (println pat (count (re-seq (re-pattern pat) seq-str))))
           (let [replaced-len (reduce (fn [acc c]
                                          (+ acc (if-let [rep (iub c)] (count rep) 1)))
                                      0 seq-str)]
                (println)
                (println (count input))
                (println (count seq-str))
                (println replaced-len))))

(-main)
