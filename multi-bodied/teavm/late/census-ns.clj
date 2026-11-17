;; pin20: census-only AOT (build.sh, preflight.sh): compile each namespace listed in late/census-ns.txt that is on this
;; classpath into the census dir. -Dcensus.dir=<census-dir> -Dcensus.list=<census-ns.txt> (clojure.main -e takes no args).
;; Absent namespaces are skipped. A namespace whose whole-file compile fails is compiled form by form (each top-level
;; form evaluated with *compile-files* on) up to its first failing form -- exactly how far a run-time source load gets
;; (cohost's try-all swallows the same failure) -- and reported PARTIAL with that error.
;; A namespace that compiles whole reports FULL.
(require (quote clojure.java.io) (quote clojure.string))
(let [dir (System/getProperty "census.dir") lst (System/getProperty "census.list")
      nss (->> (clojure.string/split-lines (slurp lst)) (map clojure.string/trim) (remove #(or (empty? %) (.startsWith ^String % "#"))) (map symbol))]
  (binding [*compile-path* dir]
    (doseq [n nss]
      (let [base (-> (name n) (.replace \- \_) (.replace \. \/))
            res (some #(when-let [u (clojure.java.io/resource (str base %))] [(str base %) u]) [".clj" ".cljc"])]
        (if-not res
          (println "CENSUS-NS" n "absent (skipped)")
          (try (compile n) (println "CENSUS-NS" n "FULL")
               (catch Throwable e
                 (let [[path u] res, ok (atom 0), bad (atom []), eof (Object.)]
                   (with-open [r (clojure.lang.LineNumberingPushbackReader. (clojure.java.io/reader u))]
                     (binding [*ns* *ns* *compile-files* true *file* path *source-path* path]
                       (loop []
                         (let [f (try (read {:eof eof :read-cond :allow} r) (catch Throwable t (swap! bad conj t) eof))]
                           (when-not (or (identical? f eof) (seq @bad))
                             (try (eval f) (swap! ok inc) (catch Throwable t (swap! bad conj t)))
                             (recur))))))
                   (println "CENSUS-NS" n "PARTIAL forms-ok" @ok "stopped-at:" (let [t (first @bad)] (str (or (.getCause ^Throwable t) t))))))))))))
  (shutdown-agents)
  (System/exit 0))
