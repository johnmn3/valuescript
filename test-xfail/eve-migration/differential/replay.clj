;; replay.clj — EM4 C5: the recorded kernel traces (fixtures/kernel-traces.edn) replayed on this host, by eve's
;; implementation (em4.differential-eve-sorted: every kind) and by the host's own collections (em4.differential/impl-host), each seed's
;; trace compared step by step. Prints one line a seed and impl — CLEAN, or DIFF with the first step that differs —
;; then the counts. Runs on the JVM (clojure, eve's :jvm roots + differential/src) and on babashka (bb -cp, the :bb
;; roots). usage: <host> replay.clj <fixtures/kernel-traces.edn> [eve|host|both]
;; Standalone script (run alone). The duplicate-require ignore covers an analyzer
;; artifact: ns-less scripts are analyzed as one shared user namespace, so this
;; file's own requires read as duplicates of sibling scripts' in the full gate
;; run. These requires are this file's own.
#_{:clj-kondo/ignore [:duplicate-require]}
(require '[clojure.edn :as edn] '[clojure.string :as str] '[em4.differential :as d])
(def path (first *command-line-args*))
(def which (or (second *command-line-args*) "both"))
(def impls (cond-> []
                   (contains? #{"eve" "both"} which) (conj (do (require 'em4.differential-eve-sorted)
                                                               ((resolve 'em4.differential-eve-sorted/impl-eve))))
                   (contains? #{"host" "both"} which) (conj (d/impl-host))))
(def rows (->> (str/split-lines (slurp path)) (filter #(str/starts-with? % "{")) (map edn/read-string)))
(def tally (atom {}))
;; splint/disable reason: the replay's measurement IS the throw — a trace step that
;; throws is recorded as data ([:threw <class> <message>]) and diffed, so the catch
;; must see every throwable the implementation under test can raise.
#_{:splint/disable [lint/catch-throwable]}
(doseq [{:keys [kind n domain seed trace]} rows
        impl impls]
       (let [mine (try (d/trace impl seed kind n domain) (catch Throwable e [[:threw (str (class e)) (ex-message e)]]))
             diff (d/first-diff trace mine)
             k [(:name impl) (if diff :diff :clean)]]
            (swap! tally update k (fnil inc 0))
            (if diff
                (println "DIFF" (name (:name impl)) kind n seed "step" (:step diff) "\n  kernel:" (pr-str (:a diff)) "\n  mine:  " (pr-str (:b diff)))
                (println "CLEAN" (name (:name impl)) kind n seed (count trace) "steps"))))
(println "TALLY" (into (sorted-map) @tally))
