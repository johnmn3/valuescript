(ns vs.host.endive-jit-test
  "The JVM runner on endive's JIT, live (IMPL-PLAN §3.7, W7-B PREP): the miniature jar
   (test-fixtures/build/jit/mini.core.jar, packed by 1brc's toolchain/build-jar.vs) run twice through
   run.endive.compiler over one tier-2 cache: a miss, then a hit with identical output; a grant narrower
   than the module's imports is refused naming the capability; two fresh builds store byte-identical artifacts.
     cd hosts/jvm && clojure -M:endive-jit-test"
  (:require [clojure.test :refer [deftest is testing run-tests]]
            [vs.host.endive-jit :as ej])
  (:import [java.nio.file Files Path]
           [java.util Comparator]))

(def jar "../../test-fixtures/build/jit/mini.core.jar")

(defn- fresh-dir []
  (str (Files/createTempDirectory "endive-jit-test" (into-array java.nio.file.attribute.FileAttribute []))))

(deftest same-jar-twice-second-run-is-a-cache-hit
  (let [cache (fresh-dir)
        r1 (ej/run-jar jar cache {:input "argv"})
        r2 (ej/run-jar jar cache {:input "argv"})]
    (is (= :miss (:cache r1)))
    (is (= :hit (:cache r2)))
    (is (= (:output r1) (:output r2)))
    (is (= (:key r1) (:key r2)))
    (is (= (:artifact-digest r1) (:artifact-digest r2)))
    (is (= "run.endive.$gen.CompiledMachine" (:machine r1) (:machine r2)))
    (is (re-find #"^sha-256:" (:endive-key r1)))
    (is (= (ej/action-key (ej/jit-action (:module-digest r1) ej/runtime "jvm-21" (:grant r1))) (:key r1)))))

(deftest grant-shape-in-the-key
  (let [cache (fresh-dir)
        policy #{"wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"}
        r1 (ej/run-jar jar cache {})
        r2 (ej/run-jar jar cache {:policy policy})]
    (is (= :miss (:cache r1)))
    (is (= :miss (:cache r2)))
    (is (not= (:key r1) (:key r2)))
    (is (= (vec (sort policy)) (:grant r2)))))

(deftest narrower-grant-refused-naming-the-capability
  (let [e (try (ej/run-jar jar (fresh-dir) {:policy #{"wasi:clocks/wall-clock" "wasi:filesystem/preopens"
                                                      "wasi:filesystem/types"}})
               nil (catch clojure.lang.ExceptionInfo e e))]
    (is (= :outside-grant (:code (ex-data e))))
    (is (= "wasi:io/streams" (:capability (ex-data e))))
    (is (re-find #"imports wasi:io/streams" (ex-message e)))))

(def gate-raw-artifact
  "endive's raw (un-normalized) output for the mini.core :vs leg, stored by the 18:49 ET gate run"
  "../../test-fixtures/build/jit/endive-gate/cache/cas/e850598fd3a3a4b2697e311deccc71612c255605f5afb60d73fd2ad25defa386")

(deftest build-twice-digests-equal
  (testing "two fresh caches in different dirs, compiles > 2 s apart (past DOS mtime resolution): same artifact digest"
    (let [r1 (ej/run-jar jar (fresh-dir) {:input "argv"})
          _ (Thread/sleep 2100)
          r2 (ej/run-jar jar (str (fresh-dir) "/nested/cache") {:input "argv"})]
      (is (= :miss (:cache r1) (:cache r2)))
      (is (= (:key r1) (:key r2)))
      (is (= (:artifact-digest r1) (:artifact-digest r2)))
      (testing "and endive's raw output from an earlier session normalizes to the same bytes; normalizing is idempotent"
        (let [raw (Files/readAllBytes (Path/of gate-raw-artifact (into-array String [])))
              n (ej/normalize-artifact raw)]
          (is (= (:artifact-digest r1) (ej/sha256-bytes n)))
          (is (= (ej/sha256-bytes n) (ej/sha256-bytes (ej/normalize-artifact n)))))))))

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.endive-jit-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
