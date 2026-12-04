(ns vs.host.endive-uber-test
  "R4 shape (c): vs.host.endive-uber builds a runnable app jar from a vs_wasm_jar, and java -jar hello.jar runs
   the leg. The fixture is test/fixtures/build/w7-invs/mini-core-compiled.jar (the same shape toolchain/dist.vs packs for
   docs/examples/app-jvm). A stock run.endive/compiler 1.2.0 cannot AOT the runner; an uber jar without
   META-INF/vs/endive-compiler-version dies in compiler-version at static init. This test builds hello.jar
   through :endive-uber and runs it.
     cd src/hosts/jvm && clojure -M:endive-uber-test (JDK 21+)"
  (:require [clojure.java.io :as io]
            [clojure.string :as str]
            [clojure.test :refer [deftest is testing run-tests]])
  (:import [java.nio.file Files Path]
           [java.util.concurrent TimeUnit]
           [java.util.zip ZipFile]))

(def leg "../../../test/fixtures/build/w7-invs/mini-core-compiled.jar")

(defn- fresh-dir []
  (str (Files/createTempDirectory "endive-uber-test" (into-array java.nio.file.attribute.FileAttribute []))))

(defn- delete-dir! [dir]
  (with-open [s (Files/walk (Path/of ^String dir (into-array String [])) (make-array java.nio.file.FileVisitOption 0))]
    (doseq [^Path p (reverse (vec (iterator-seq (.iterator s))))] (Files/deleteIfExists p))))

(defn- proc! [argv dir env]
  (let [pb (doto (ProcessBuilder. ^java.util.List (vec argv))
             (.directory (io/file dir))
             (.redirectErrorStream false))
        e (.environment pb)]
    (doseq [[k v] env] (if (nil? v) (.remove e k) (.put e k v)))
    (let [p (.start pb)
          err (future (slurp (.getErrorStream p)))
          out (slurp (.getInputStream p))]
      (when-not (.waitFor p 10 TimeUnit/MINUTES)
        (.destroyForcibly p)
        (throw (ex-info "process timed out" {:argv argv})))
      {:exit (.exitValue p) :out out :err @err})))

(defn- zip-text [jar name]
  (with-open [z (ZipFile. ^String jar)]
    (when-let [e (.getEntry z name)]
      (with-open [in (.getInputStream z e)]
        (String. (.readAllBytes in) java.nio.charset.StandardCharsets/UTF_8)))))

(deftest the-uber-jar-builds-and-hello-jar-runs
  (let [t (fresh-dir)
        hello (str t "/hello.jar")
        cache (str t "/jit-cache")
        version (str/trim (slurp "endive-patch/VERSION"))
        java (str (System/getProperty "java.home") "/bin/java")
        ;; clojure -M:endive-uber, same command vs dist jvm runs from src/hosts/jvm
        built (proc! ["clojure" "-M:endive-uber" leg hello] "." {})]
    (testing "clojure -M:endive-uber writes hello.jar"
      (is (= 0 (:exit built)) (str (:err built) (:out built)))
      (is (re-find #"endive-uber: .*hello\.jar" (:out built)))
      (is (.isFile (io/file hello)))
      (is (= (str version "\n") (zip-text hello "META-INF/vs/endive-compiler-version"))))
    (testing "java -jar hello.jar prints the leg and exits 0 (miss, then hit)"
      (let [run1 (proc! [java "-jar" hello] t {"VS_JIT_CACHE" cache})
            run2 (proc! [java "-jar" hello] t {"VS_JIT_CACHE" cache})]
        (is (= 0 (:exit run1)) (str (:err run1) (:out run1)))
        (is (= ":mini.core/ok\n" (:out run1)))
        (is (= 0 (:exit run2)) (str (:err run2) (:out run2)))
        (is (= ":mini.core/ok\n" (:out run2)))))
    (delete-dir! t)))

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.endive-uber-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
