(ns vs.host.boot-test
  "vs.host.boot's pre-cache, live, in fresh JVMs over a private .work (VS_HOST_CLASSES, VS_HOST_JAR and the AOT cache
   in a temp dir; the host's src/ and deps.edn untouched): the first run compiles, packs and trains (the pre-cache
   event) and prints the program's output; the second takes the fast path with no event; a class newer than the jar
   repacks it; a stale stamp retrains the AOT cache; the jar is the same bytes when packed again; the launch file
   starts the alias without the clojure script. The program is vs.host.endive-wasm-run on fib (prints 196418).
     cd src/hosts/jvm && clojure -M:boot-test (JDK 25+: -XX:AOTCache)"
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing run-tests]])
  (:import [java.nio.file Files Path]
           [java.util.concurrent TimeUnit]))

(def fib "../../../test/fixtures/build/jit/bench/fib.wasm")

(defn- fresh-dir []
  (str (Files/createTempDirectory "boot-test" (into-array java.nio.file.attribute.FileAttribute []))))

(defn- delete-dir! [dir]
  (with-open [s (Files/walk (Path/of ^String dir (into-array String [])) (make-array java.nio.file.FileVisitOption 0))]
    (doseq [^Path p (reverse (vec (iterator-seq (.iterator s))))] (Files/deleteIfExists p))))

(defn- jar? [^String e] (str/ends-with? e ".jar"))

(defn- child-cp
  "the alias's classpath shape: the host jar first, then this JVM's jars, then its directories (src/, test/)"
  [t]
  (let [cp (str/split (System/getProperty "java.class.path") #":")]
    (str/join ":" (concat [(str t "/host/host.jar")] (filter jar? cp) (remove jar? cp)))))

(defn- proc! [argv t]
  (let [pb (doto (ProcessBuilder. ^java.util.List (vec argv))
             (.redirectErrorStream false))
        env (.environment pb)]
    (.put env "VS_HOST_CLASSES" (str t "/classes"))
    (.put env "VS_HOST_JAR" (str t "/host/host.jar"))
    (.put env "VS_BOOT_TRACE" "1")
    (let [p (.start pb)
          err (future (slurp (.getErrorStream p)))
          out (slurp (.getInputStream p))]
      (.waitFor p 10 TimeUnit/MINUTES)
      {:exit (.exitValue p) :out out :err @err})))

(defn- boot! [t]
  (let [java (str (System/getProperty "java.home") "/bin/java") aot (str t "/host/x.aot")]
    (proc! [java "--enable-native-access=ALL-UNNAMED" "-Xss64m" (str "-XX:AOTCache=" aot) (str "-Dvs.host.aot=" aot)
            "-Xlog:aot*=off,cds*=off" "-cp" (child-cp t) "clojure.main" "-m" "vs.host.boot" "vs.host.endive-wasm-run"
            fib "-O" "--cache" (str t "/wasm-cache")]
           t)))

(defn- bytes-of ^bytes [p] (Files/readAllBytes (Path/of ^String p (into-array String []))))

(deftest the-first-run-pre-caches-and-later-runs-use-it
  (let [t (fresh-dir) aot (str t "/host/x.aot") jar (str t "/host/host.jar")
        r1 (boot! t)]
    (testing "run 1: the pre-cache event (classes, jar, AOT cache) and the program's output"
      (is (= 0 (:exit r1)) (:err r1))
      (is (= "196418\n" (:out r1)))
      (is (re-find #"pre-cached .*vs\.host\.endive-wasm-run" (:err r1)))
      (is (re-find #"packed \d+ classes into " (:err r1)))
      (is (re-find #"AOT cache .*x\.aot trained" (:err r1)))
      (is (.isFile (java.io.File. jar)))
      (is (.isFile (java.io.File. aot)))
      (is (.isFile (java.io.File. (str aot ".stamp")))))
    (let [r2 (boot! t)]
      (testing "run 2: the fast path, no event"
        (is (= 0 (:exit r2)))
        (is (= "196418\n" (:out r2)))
        (is (re-find #"fast path" (:err r2)))
        (is (not (re-find #"pre-cached|packed|trained" (:err r2))))))
    (testing "packing again gives the same jar bytes"
      (let [before (bytes-of jar)]
        (.setLastModified (java.io.File. jar) 0)            ; older than every class: stale
        (let [r (boot! t)]
          (is (re-find #"packed \d+ classes" (:err r)))
          (is (= "196418\n" (:out r)))
          (is (java.util.Arrays/equals before (bytes-of jar))))))
    (testing "a stale stamp retrains the AOT cache"
      (spit (str aot ".stamp") "not this JVM")
      (let [r (boot! t)]
        (is (re-find #"AOT cache .* trained" (:err r)))
        (is (= "196418\n" (:out r)))
        (is (not= "not this JVM" (slurp (str aot ".stamp"))))))
    (testing "the launch file starts the alias without the clojure script"
      (let [f (str t "/host/x.args")]
        (is (.isFile (java.io.File. f)))
        (let [r (proc! [(str (System/getProperty "java.home") "/bin/java") (str "@" f) fib "-O" "--cache" (str t "/wasm-cache")] t)]
          (is (= 0 (:exit r)) (:err r))
          (is (= "196418\n" (:out r)))
          (is (re-find #"launched from the launch file" (:err r))))))
    (delete-dir! t)))

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.boot-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
