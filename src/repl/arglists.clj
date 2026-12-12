;; arglists.clj — babashka: one line of src/repl/arglists.tsv per name read on stdin, the name, a tab, then its
;; :arglists as a vector of vectors of parameter names (a destructuring parameter is "_"), or - when the name has none
;; or is a macro. Read by src/repl/gen_vocab.vs; run by src/repl/gen-vocab --arglists (a VS program cannot start bb).
(require '[clojure.string] '[clojure.set] '[clojure.walk] '[clojure.edn])
(doseq [n (line-seq (java.io.BufferedReader. *in*))]
  (let [s (symbol n)
        v (try (if (namespace s) (resolve s) (ns-resolve 'clojure.core s)) (catch Exception _ nil))
        m (when (var? v) (meta v))
        al (:arglists m)]
    (println (str n "\t" (if (and al (not (:macro m)))
                            (pr-str (vec (map (fn [a] (vec (map (fn [p] (if (symbol? p) (str p) "_")) a))) al)))
                            "-")))))
