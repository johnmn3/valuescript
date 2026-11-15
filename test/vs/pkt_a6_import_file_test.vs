(ns pkt-a6-import-file-test
  "UP1 A6 — the integration proof: a namespace in JVM-Clojure spelling, with nothing but an :import, runs end to end.
   The launcher loads vs.interop and the shims from the text (THE JAVA PRELUDE), the analyzer lowers the Java
   spellings — (File. p), File/separator, (.getName f), (instance? File f), (class f), Paths/get — and core slurp /
   spit take a File. Paths/get beside core get is the core-name fix in its real setting: java.nio.file.Paths defines
   `get`, and core get must stay core."
  (:require [clojure.test :refer [deftest is testing]])
  (:import [java.io File]
           [java.nio.file Paths]))

(deftest a-file-by-its-java-spelling
  (let [f (File. "a/b/c.txt")]
    (testing "the constructor, the methods, the static field"
      (is (= "c.txt" (.getName f)))
      (is (= "a/b" (.getParent f)))
      (is (= "a/b/c.txt" (.getPath f)))
      (is (= "a/b/c.txt" (.toString f)))
      (is (= "/" File/separator)))
    (testing "the class"
      (is (instance? File f))
      (is (not (instance? File "a/b/c.txt")))
      (is (= File (class f)))
      (is (= "java.io.File" (.getName (class f)))))))

(deftest paths-get-beside-core-get
  (is (= "a/b" (.toString (Paths/get "a/b"))))
  (is (= "c" (.toString (.getFileName (Paths/get "a/b/c")))))
  (is (= 1 (get {:a 1} :a)))
  (is (= 1 (:a {:a 1}))))

(deftest slurp-and-spit-take-a-file
  (if (.isDirectory (File. "/tmp"))
    (let [f (File. "/tmp/pkt_a6_import_file.txt")]
      (spit f "hello")
      (spit f ", world" :append true)
      (is (= "hello, world" (slurp f)))
      (is (= "hello, world" (slurp "/tmp/pkt_a6_import_file.txt")))
      (is (.exists f))
      (is (.delete f))
      (is (not (.exists f))))
    (println "SKIP slurp-and-spit-take-a-file: no /tmp in the preopen (run from a directory holding tmp/)")))
