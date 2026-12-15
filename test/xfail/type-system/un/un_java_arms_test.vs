;; vs-test-timeout: 300
;; gaps: TS-UN.2
(ns vs.un-java-arms-test
  "Unit N of docs/type-system/PLAN.md (docs/type-system/UN-one-number-system.md §3 N.6, Q-N1): a vs.* namespace with no
   language marker calls the program-runtime arms (analyzer_scope.vs JAVA-ARMS: System/currentTimeMillis,
   System/nanoTime, System/getenv, System/exit, Thread/sleep) as Clojure does, since Clojure imports java.lang in every
   namespace. The producer is analyzer.vs's qualified-symbol arm: unknown-alias? refused a one-segment prefix it could
   not resolve, and it exempted mmap and wasi but not these classes.
   Red: on pair 95a011ef a vs.* namespace that carries no marker stops at \"No such namespace: System\" (MEASURED
   2026-12-12, the corpus unmarked, one file a session: 26 E rows, all of them these arms, in analyzer, core, jit_wasm,
   macros and runtime_abi). Green once the re-stamp landing (L1) carries the exemption."
  (:require [clojure.test :refer [deftest is testing]]))

(defn now-ms [] (System/currentTimeMillis))
(defn now-ns [] (System/nanoTime))
(defn env [k] (System/getenv k))
(defn nap [ms] (Thread/sleep ms))
(defn never-called [] (System/exit 3))      ;; compiles; calling it would end the run

(deftest java-arms-in-a-vs-namespace
  (testing "System/currentTimeMillis answers a time after 2026-01-01"
    (is (> (now-ms) 1767225600000)))
  (testing "System/nanoTime does not go backwards"
    (let [a (now-ns) b (now-ns)] (is (<= a b))))
  (testing "System/getenv answers a string or nil, and nil for a variable no host sets"
    (let [h (env "HOME")] (is (or (nil? h) (string? h))))
    (is (nil? (env "VS_UN_JAVA_ARMS_NO_SUCH_VARIABLE"))))
  (testing "Thread/sleep 0 returns"
    (nap 0)
    (is true "returned from (Thread/sleep 0)"))
  (testing "System/exit compiles in a fn that is not called"
    (is (fn? never-called))))

(deftest java-arms-at-the-call-site
  (testing "the arms spelled at the call site, not only through a defn"
    (is (pos? (System/currentTimeMillis)))
    (is (nil? (System/getenv "VS_UN_JAVA_ARMS_NO_SUCH_VARIABLE")))
    (Thread/sleep 0)
    (is true "returned from (Thread/sleep 0)")))
