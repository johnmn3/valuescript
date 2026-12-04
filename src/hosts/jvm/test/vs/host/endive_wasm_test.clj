(ns vs.host.endive-wasm-test
  "Track A's wasm-emitting backend (vs.host.endive-wasm) and its cached runner (vs.host.endive-wasm-run), live, on
   real VS legs (test/fixtures/build/jit/bench/fib.wasm prints 196418; test/fixtures/build/w7-invs/mini-core-compiled.wasm
   prints :mini.core/ok). What the speedups must not change: the emitted bytes do not depend on the parallel parse's
   piece count or the emitter's thread count, at -O0, -O and -O2; -O0 re-emits the code section byte for byte; the
   runner prints the program's output on a miss and on a hit, and a hit compiles nothing.
     cd src/hosts/jvm && clojure -M:endive-wasm-test (JDK 22+)"
  (:require [clojure.edn :as edn]
            [clojure.test :refer [deftest is testing run-tests]]
            [vs.host.endive-wasm :as ew])
  (:import [java.nio.file Files Path]
           [java.util.concurrent TimeUnit]))

(def fib "../../../test/fixtures/build/jit/bench/fib.wasm")
(def mini "../../../test/fixtures/build/w7-invs/mini-core-compiled.wasm")

(defn- bytes-of ^bytes [p] (Files/readAllBytes (Path/of ^String p (into-array String []))))

(defn- with-threads [k f]
  (let [old (System/getProperty "vs.endive.emit.threads")]
    (System/setProperty "vs.endive.emit.threads" (str k))
    (try (f) (finally (if old (System/setProperty "vs.endive.emit.threads" old) (System/clearProperty "vs.endive.emit.threads"))))))

(defn- digest [^bytes b] (apply str (map #(format "%02x" (bit-and (int %) 255)) (.digest (java.security.MessageDigest/getInstance "SHA-256") b))))

(deftest emitted-bytes-do-not-depend-on-pieces-or-threads
  (doseq [leg [fib mini] level [0 1 2]]
    (testing (str leg " at level " level)
      (let [in (bytes-of leg)
            base (with-threads 1 #(:bytes (ew/emit in level)))     ; endive's whole validated parse, one emitter thread
            variants (for [pieces [1 3 8] threads [1 4 8]]
                       [pieces threads (with-threads threads #(:bytes (ew/emit-parsed in (ew/parse-chunked in pieces) level nil)))])]
        (doseq [[pieces threads b] variants]
          (is (java.util.Arrays/equals ^bytes base ^bytes b) (str "pieces " pieces " threads " threads)))
        (is (java.util.Arrays/equals ^bytes base ^bytes (:bytes (ew/emit-fast in level))))
        (when (zero? level)
          (testing "-O0 is the identity backend: its output re-emits to itself byte for byte (the legs' own code
                    differs only in non-minimal LEBs, which the backend writes minimal)"
            (let [o0 (:bytes (ew/emit in 0)) again (ew/emit o0 0)]
              (is (<= (alength ^bytes o0) (alength in)))
              (is (:code-identical again))
              (is (java.util.Arrays/equals ^bytes o0 ^bytes (:bytes again))))))))))

(deftest the-passes-rewrite-and-stay-deterministic
  (let [in (bytes-of fib)
        r1 (ew/emit in 1) r2 (ew/emit in 2)]
    (is (not (:code-identical r1)))
    (is (pos? (reduce + (vals (:rewrites r1)))))
    (is (= (digest (:bytes r2)) (digest (:bytes (ew/emit in 2)))))))

(defn- fresh-dir []
  (str (Files/createTempDirectory "endive-wasm-test" (into-array java.nio.file.attribute.FileAttribute []))))

(defn- delete-dir! [dir]
  (with-open [s (Files/walk (Path/of ^String dir (into-array String [])) (make-array java.nio.file.FileVisitOption 0))]
    (doseq [^Path p (reverse (vec (iterator-seq (.iterator s))))] (Files/deleteIfExists p))))

(defn- run!
  "one fresh JVM of the runner: {:exit :out :receipt}"
  [leg level cache]
  (let [java (str (System/getProperty "java.home") "/bin/java")
        rc (str cache "/receipt.edn")
        argv [java "--enable-native-access=ALL-UNNAMED" "-Xss64m" "-cp" (System/getProperty "java.class.path") "clojure.main"
              "-m" "vs.host.endive-wasm-run" leg level "--cache" cache "--receipt" rc]
        p (-> (ProcessBuilder. ^java.util.List argv) (.redirectError java.lang.ProcessBuilder$Redirect/DISCARD) (.start))
        out (slurp (.getInputStream p))]
    (.waitFor p 10 TimeUnit/MINUTES)
    {:exit (.exitValue p) :out out :receipt (edn/read-string (slurp rc))}))

(deftest the-runner-caches-what-the-cold-path-makes
  (doseq [[leg want] [[fib "196418\n"] [mini ":mini.core/ok\n"]]]
    (testing leg
      (let [cache (fresh-dir)
            miss (run! leg "-O" cache)
            hit (run! leg "-O" cache)]
        (is (= 0 (:exit miss) (:exit hit)))
        (is (= want (:out miss) (:out hit)))
        (is (= :miss (get-in miss [:receipt :cache])))
        (is (= :hit (get-in hit [:receipt :cache])))
        (is (= (get-in miss [:receipt :key]) (get-in hit [:receipt :key])))
        (is (nil? (get-in hit [:receipt :emit])) "a hit parses, emits and compiles nothing")
        (delete-dir! cache)))))

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.endive-wasm-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
