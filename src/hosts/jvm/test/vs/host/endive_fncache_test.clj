(ns vs.host.endive-fncache-test
  "Our endive build's per-function compile cache (endive-patch/, vs.host.endive-fncache), live: each compile is a fresh
   JVM running vs.host.endive-fncache-bench on a real VS leg (test/fixtures/build/jit/bench/fib.wasm, which prints
   196418, and test/fixtures/build/w7-invs/mini-core-compiled.wasm, which prints :mini.core/ok) over one cache dir.
     cd src/hosts/jvm && clojure -M:endive-fncache-test"
  (:require [clojure.edn :as edn]
            [clojure.test :refer [deftest is testing run-tests]]
            [vs.host.endive-fncache :as fnc])
  (:import [java.nio.file Files Path]
           [java.util.concurrent TimeUnit]))

(def fib "../../../test/fixtures/build/jit/bench/fib.wasm")
(def mini "../../../test/fixtures/build/w7-invs/mini-core-compiled.wasm")

(defn- fresh-dir []
  (str (Files/createTempDirectory "endive-fncache-test" (into-array java.nio.file.attribute.FileAttribute []))))

(defn- delete-dir!
  "deletes dir (the exact directory fresh-dir made) and what is in it"
  [dir]
  (with-open [s (Files/walk (Path/of ^String dir (into-array String [])) (make-array java.nio.file.FileVisitOption 0))]
    (doseq [^Path p (reverse (vec (iterator-seq (.iterator s))))] (Files/deleteIfExists p))))

(defn- entries [dir]
  (with-open [s (Files/walk (Path/of ^String dir (into-array String [])) (make-array java.nio.file.FileVisitOption 0))]
    (count (filter #(Files/isRegularFile ^Path % (make-array java.nio.file.LinkOption 0)) (iterator-seq (.iterator s))))))

(defn- compile-run
  "one fresh JVM: compile leg (with the function cache over dir, when given) and run it; the bench's EDN line"
  [leg dir & props]
  (let [java (str (System/getProperty "java.home") "/bin/java")
        argv (concat [java "-Xss64m"] props ["-cp" (System/getProperty "java.class.path") "clojure.main"
                                             "-m" "vs.host.endive-fncache-bench" leg] (when dir ["--fn" dir]))
        p (-> (ProcessBuilder. ^java.util.List (vec argv)) (.redirectErrorStream true) (.start))
        out (slurp (.getInputStream p))]
    (.waitFor p 10 TimeUnit/MINUTES)
    (or (some->> (re-find #"\{:compile-ms.*" out) edn/read-string)
        (throw (ex-info (str "no result line from " leg ": " out) {:out out})))))

(deftest on-by-default
  (is (true? fnc/default-on?))
  (when-not (System/getProperty "vs.endive.fncache")
    (is (= (str (System/getProperty "user.home") "/.cache/vs-hosts/endive-fn") (fnc/root)))))

(deftest cold-then-seen-then-a-new-program
  (let [dir (fresh-dir)
        cold (compile-run fib dir)
        seen (compile-run fib dir)
        new-program (compile-run mini dir)]
    (testing "cold: nothing to reuse; the store runs after the compile and is on disk when the JVM is gone"
      (is (= "196418\n" (:stdout cold)))
      (is (zero? (get-in cold [:fn :hits])))
      (is (pos? (get-in cold [:fn :puts]))))
    (testing "the same module again: every lookup hits, nothing is stored"
      (is (= "196418\n" (:stdout seen)))
      (is (zero? (get-in seen [:fn :misses])))
      (is (zero? (get-in seen [:fn :puts]))))
    (testing "another program over the same dir reuses the groups it shares"
      (is (= ":mini.core/ok\n" (:stdout new-program)))
      (is (pos? (get-in new-program [:fn :hits]))))
    (is (pos? (entries dir)))
    (delete-dir! dir)))

(deftest verify-mode-matches-a-fresh-compile
  ;; -Dendive.functionCache.verify=true compiles everything fresh and compares each cached record, lineage edit and
  ;; layout bundle with it; a difference throws, and the bench prints no result line
  (let [dir (fresh-dir)
        v "-Dendive.functionCache.verify=true"]
    (is (= "196418\n" (:stdout (compile-run fib dir v))))
    (is (= "196418\n" (:stdout (compile-run fib dir v))))
    (is (= ":mini.core/ok\n" (:stdout (compile-run mini dir v))))
    (delete-dir! dir)))

(deftest store-modes-all-reach-disk
  (doseq [mode ["compiled" "exit" "now"]]
    (testing mode
      (let [dir (fresh-dir)
            r (compile-run fib dir (str "-Dvs.endive.fncache.store=" mode))]
        (is (= "196418\n" (:stdout r)))
        (is (pos? (entries dir)))
        (is (zero? (get-in (compile-run fib dir) [:fn :misses])))
        (delete-dir! dir)))))

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.endive-fncache-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
