(ns vs.host.endive-jit-test
  "The JVM runner on endive's JIT, live (IMPL-PLAN §3.7, W7-B PREP): the miniature jar
   (test/fixtures/build/jit/mini.core.jar, packed by 1brc's toolchain/build-jar.vs) run twice through
   run.endive.compiler over one tier-2 cache: a miss, then a hit with identical output; a grant narrower
   than the module's imports is refused naming the capability; two fresh builds store byte-identical artifacts.
     cd src/hosts/jvm && clojure -M:endive-jit-test"
  (:require [clojure.test :refer [deftest is testing run-tests]]
            [vs.host.endive-jit :as ej])
  (:import [java.nio.file Files Path]
           [java.util Comparator]))

(def jar "../../../test/fixtures/build/jit/mini.core.jar")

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
  "the artifact for the mini.core :vs leg stored by the gate run (two JVMs of clojure -M:endive-jit on our endive
   build 1.2.0-vs-fncache.7, Nov 30 2026; test/fixtures/build/jit/endive-gate), from an earlier session than this one"
  "../../../test/fixtures/build/jit/endive-gate/cache/cas/6a68e1fe754808221f3ae3d6324560be2c090da63063c7ca950942f3bfbbaf0c")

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

(defn- delete-dir!
  "deletes dir (the exact directory fresh-dir made) and what is in it"
  [dir]
  (with-open [s (Files/walk (Path/of ^String dir (into-array String [])) (make-array java.nio.file.FileVisitOption 0))]
    (doseq [^Path p (reverse (vec (iterator-seq (.iterator s))))] (Files/deleteIfExists p))))

(defn- with-fncache [v f]
  (let [old (System/getProperty "vs.endive.fncache")]
    (System/setProperty "vs.endive.fncache" v)
    (try (f) (finally (if old (System/setProperty "vs.endive.fncache" old) (System/clearProperty "vs.endive.fncache"))))))

(deftest the-key-names-our-endive-build
  (testing "the runtime's version is read from the loaded compiler jar, and it is endive-patch/VERSION"
    (is (= (clojure.string/trim (slurp "endive-patch/VERSION")) (:version ej/runtime) (ej/compiler-version)))
    (is (not= "1.2.0" (:version ej/runtime))))
  (testing "so stock 1.2.0's key and ours differ for the same module, platform and grant"
    (let [r (ej/run-jar jar (fresh-dir) {:input "argv"})]
      (is (not= (:key r) (ej/action-key (ej/jit-action (:module-digest r) {:id "endive" :version "1.2.0"} "jvm-21"
                                                         (:grant r))))))))

(deftest function-cache-on-off-and-hit-store-the-same-bytes
  ;; our build emits classes in parallel, and a function-cache hit returns them in another order than a fresh
  ;; compile; the stored artifact must not depend on that (nor on the cache being on), only on the key
  (let [fn-dir (fresh-dir)
        dirs (atom [fn-dir])
        run (fn [fnc] (let [c (fresh-dir)] (swap! dirs conj c) (with-fncache fnc #(ej/run-jar jar c {:input "argv"}))))
        off (run "off")
        cold (run fn-dir)
        seen (run fn-dir)]
    (is (= :miss (:cache off) (:cache cold) (:cache seen)))
    (is (= (:key off) (:key cold) (:key seen)))
    (is (= (:artifact-digest off) (:artifact-digest cold) (:artifact-digest seen)))
    (is (= (:output off) (:output cold) (:output seen)))
    (testing "and a scrambled entry order normalizes to the same bytes"
      (let [raw (Files/readAllBytes (Path/of gate-raw-artifact (into-array String [])))
            entries (with-open [in (java.util.zip.ZipInputStream. (java.io.ByteArrayInputStream. raw))]
                      (loop [acc []] (if-let [e (.getNextEntry in)] (recur (conj acc [(.getName e) (.readAllBytes in)])) acc)))
            bo (java.io.ByteArrayOutputStream.)]
        (with-open [zo (java.util.zip.ZipOutputStream. bo)]
          (doseq [[^String nm ^bytes body] (reverse entries)] (.putNextEntry zo (java.util.zip.ZipEntry. nm)) (.write zo body) (.closeEntry zo)))
        (is (> (count entries) 2))
        (is (= (ej/sha256-bytes raw) (ej/sha256-bytes (ej/normalize-artifact (.toByteArray bo)))))))
    (doseq [d @dirs] (delete-dir! d))))

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.endive-jit-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
