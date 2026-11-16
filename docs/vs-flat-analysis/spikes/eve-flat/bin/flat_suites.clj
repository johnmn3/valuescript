;; flat_suites.clj — run this tree's flat test namespaces one by one in ONE JVM; a line per namespace, failures printed
;; by clojure.test as usual. Namespaces come from the command line, else the default list (every *_test under
;; test/eve/flat that the JVM reads, plus eve.flat-smoke-test).
(require '[clojure.test :as t] '[clojure.string :as str])
(def default-nses
  '[eve.flat.chunk-test eve.flat.check-test eve.flat.io-test eve.flat.column-test eve.flat.container-test
    eve.flat.contract-test eve.flat.requirements-test eve.flat.sister-test eve.flat.proto-types-test
    eve.flat.own-type-delivery-test eve.flat.list-test eve.flat.dataset-batch-test eve.flat.tally-count-test
    eve.flat.stream-test eve.flat.build-test eve.flat.image-test eve.flat.place-test eve.flat.alloc-run-test
    eve.flat.host-suite-test eve.flat-smoke-test eve.flat.journal-test eve.flat.disk-test eve.flat.transfer-test])
(def nses (if (seq *command-line-args*) (mapv symbol *command-line-args*) default-nses))
(println "SUITES java" (System/getProperty "java.version") "clojure" (clojure-version) "namespaces" (count nses))
(def totals (atom {:test 0 :pass 0 :fail 0 :error 0}))
(doseq [n nses]
  (let [t0 (System/currentTimeMillis)
        res (try (require n)
                 (binding [t/*test-out* *out*] (t/run-tests n))
                 (catch Throwable e
                   (println "SUITE-LOAD-ERROR" n (.getName (class e)) (str/replace (str (.getMessage e)) #"\n" " "))
                   {:test 0 :pass 0 :fail 0 :error 1 :load-error true}))
        ms (- (System/currentTimeMillis) t0)]
    (swap! totals (fn [m] (merge-with + m (select-keys res [:test :pass :fail :error]))))
    (println (str "SUITE " n " tests=" (:test res) " pass=" (:pass res) " fail=" (:fail res) " error=" (:error res)
                  (when (:load-error res) " LOAD-ERROR") " ms=" ms))
    (flush)))
(println "SUITES-TOTAL" (pr-str @totals))
(shutdown-agents)
(System/exit 0)
