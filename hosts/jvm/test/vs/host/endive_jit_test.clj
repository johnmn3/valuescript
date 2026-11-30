(ns vs.host.endive-jit-test
  "The JVM runner on endive's JIT, live (IMPL-PLAN §3.7, W7-B PREP): the miniature jar
   (test-fixtures/build/jit/mini.core.jar, packed by 1brc's toolchain/build-jar.vs) run twice through
   run.endive.compiler over one tier-2 cache: a miss, then a hit with identical output; a grant narrower
   than the module's imports is refused naming the capability.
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

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.endive-jit-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
