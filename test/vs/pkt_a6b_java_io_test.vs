(ns pkt-a6b-java-io-test
  "UP1 packet A6b — clojure.java.io over the java.io / java.net shims: the coercions, the IOFactory dispatch and its
   messages, copy, file, and -slurp / -spit (slurp and spit over any source). The file-backed half runs where the
   working directory holds tmp/ (the UP1 harness's scratch does; elsewhere it is skipped, never written):
     cd \"$(mktemp -d)\" && mkdir tmp && <worktree>/vs/bin/vs test pkt_a6b_java_io"
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [clojure.java.io :as io]
            [java.io.ByteArrayOutputStream]
            [java.io.FileWriter]
            [java.io.FileReader]
            [java.io.PipedInputStream]
            [java.io.PipedOutputStream]))

(defn- new*
  ([cn] (i/construct cn))
  ([cn a] (i/construct cn a))
  ([cn a b] (i/construct cn a b))
  ([cn a b c] (i/construct cn a b c)))
(defn- call
  ([x m] (i/invoke x m))
  ([x m a] (i/invoke x m a))
  ([x m a b] (i/invoke x m a b))
  ([x m a b c] (i/invoke x m a b c)))
(defn- thrown [f] (try (f) :no-throw (catch :default e [(i/class-name-of e) (ex-message e)])))

(deftest factories
  (testing "reader / writer / input-stream / output-stream wrap as Clojure's IOFactory does"
    (is (= "java.io.BufferedReader" (i/class-name-of (io/reader (new* "java.io.StringReader" "x")))))
    (let [br (io/reader (new* "java.io.StringReader" "x"))] (is (= br (io/reader br))))
    (is (= "java.io.BufferedWriter" (i/class-name-of (io/writer (new* "java.io.StringWriter")))))
    (is (= "java.io.BufferedInputStream" (i/class-name-of (io/input-stream (new* "java.io.ByteArrayInputStream" "x")))))
    (is (= "java.io.BufferedOutputStream" (i/class-name-of (io/output-stream (new* "java.io.ByteArrayOutputStream"))))))
  (testing "nil and other values refuse with Clojure's messages (exceptions / host faults c6292, io c0344)"
    (is (= ["java.lang.IllegalArgumentException" "Cannot open <nil> as a Writer."] (thrown (fn [] (io/writer nil)))))
    (is (= ["java.lang.IllegalArgumentException" "Cannot open <nil> as a Reader."] (thrown (fn [] (io/reader nil)))))
    (is (= ["java.lang.IllegalArgumentException" "Cannot open <42> as an InputStream."] (thrown (fn [] (io/reader 42)))))
    (is (= ["java.lang.IllegalArgumentException" "Can not write to non-file URL <http://example.com/x>"]
           (thrown (fn [] (io/writer (new* "java.net.URL" "http://example.com/x"))))))
    (is (= ["java.lang.IllegalArgumentException" "Can not write to non-file URL <http://example.com/x>"]
           (thrown (fn [] (io/output-stream (new* "java.net.URL" "http://example.com/x"))))))))

(deftest coercions-and-files
  (testing "as-file / as-url / file"
    (is (= nil (io/as-file nil)))
    (is (= (new* "java.io.File" "a/b") (io/as-file "a/b")))
    (is (= "/tmp/a b" (call (io/as-file (new* "java.net.URL" "file:/tmp/a%20b")) "getPath")))
    (is (= "file:/tmp/x" (call (io/as-url (new* "java.io.File" "/tmp/x")) "toString")))
    (is (= ["a/b/c" "a/b"] [(call (io/file "a" "b" "c") "getPath") (call (io/file (io/file "a") "b") "getPath")]))
    (is (= ["java.lang.IllegalArgumentException" "/b is not a relative path"] (thrown (fn [] (io/file "a" "/b")))))
    (is (= ["java.lang.IllegalArgumentException" "Not a file: http://e.com/x"]
           (thrown (fn [] (io/as-file (new* "java.net.URL" "http://e.com/x")))))))
  (testing "resource: no classpath"
    (is (= nil (io/resource "clojure/core.clj")))))

(deftest copy-and-slurp
  (testing "copy from a string, a reader, bytes; to a writer and a stream"
    (let [sw (new* "java.io.StringWriter")]
      (io/copy "copied" sw)
      (io/copy (new* "java.io.StringReader" "+r") sw)
      (io/copy (new* "java.io.ByteArrayInputStream" "+b") sw)
      (is (= "copied+r+b" (call sw "toString"))))
    (let [o (new* "java.io.ByteArrayOutputStream")]
      (io/copy "hé" o)
      (is (= 3 (call o "size")))))
  (testing "slurp of a reader, an input stream; malformed bytes replaced (charsets / malformed UTF-8 c5880)"
    (is (= "text" (io/-slurp (new* "java.io.StringReader" "text") nil)))
    (is (= [97 65533 65533 98] (mapv int (io/-slurp (new* "java.io.ByteArrayInputStream" [97 -64 -81 98]) nil)))))
  (testing "spit into an output stream and into a writer (streams c5864, c5865)"
    (let [o (new* "java.io.ByteArrayOutputStream")] (io/-spit o "hi" nil) (is (= "hi" (call o "toString"))))
    (let [w (new* "java.io.StringWriter")] (io/-spit w "hey" nil) (is (= "hey" (call w "toString")))))
  (testing "spit through a pipe, slurp from its other end (c5861)"
    (let [in (new* "java.io.PipedInputStream") out (new* "java.io.PipedOutputStream")]
      (call in "connect" out)
      (future (io/-spit out "Hello World" nil))
      (is (= "Hello World" (io/-slurp in nil)))))
  (testing "spit to nil (c6292)"
    (is (= ["java.lang.IllegalArgumentException" "Cannot open <nil> as a Writer."] (thrown (fn [] (io/-spit nil "x" nil)))))))

(deftest file-backed
  (let [f (try (java.io.File/createTempFile "a6bio" ".txt") (catch :default e nil))]
    (if (nil? f)
      (println "SKIP file-backed: no writable /tmp in the working directory")
      (do
        (testing "spit and slurp through a File, its path and a file: URL (io c0341, c0343)"
          (io/-spit f "abc\ndef" nil)
          (is (= ["abc\ndef" "abc\ndef" "abc\ndef"]
                 [(io/-slurp f nil) (io/-slurp (call f "getPath") nil) (io/-slurp (call f "toURL") nil)]))
          (io/-spit (call f "toURL") "+more" {:append true})
          (is (= "abc\ndef+more" (io/-slurp f nil))))
        (testing "a reader over the file keeps mark and reset (io / reader mark and reset c6680, c6684)"
          (io/-spit f "abcdef" nil)
          (let [r (io/reader f)
                a (call r "read")
                _ (call r "mark" 1)
                b (call r "read")
                _ (call r "reset")
                b2 (call r "read")
                c (call r "read")]
            (is (= [97 98 98 99] [a b b2 c]))
            (call r "close"))
          (is (= ["java.io.IOException" "Stream not marked"] (thrown (fn [] (call (io/reader f) "reset"))))))
        (testing "bytes written through output-stream read back through every door (c5880-c5882)"
          (let [g (java.io.File/createTempFile "a6bbin" ".bin")]
            (let [o (io/output-stream g)] (call o "write" [97 -32 -128 -81 98]) (call o "close"))
            (is (= [5 [97 65533 65533 65533 98] [97 65533 65533 65533 98]]
                   [(call g "length") (mapv int (io/-slurp g nil)) (mapv int (io/-slurp (io/reader g) nil))]))))
        (testing "a missing path is FileNotFoundException naming it (io / slurp open failures c3701, c3704)"
          (let [p (str (call f "getPath") ".nope")]
            (is (= ["java.io.FileNotFoundException" (str p " (No such file or directory)")]
                   (thrown (fn [] (io/input-stream p)))))
            (is (= (thrown (fn [] (io/input-stream p))) (thrown (fn [] (new* "java.io.FileInputStream" p)))))))
        (testing "a FileWriter, a FileReader"
          (let [w (new* "java.io.FileWriter" f)] (call w "write" "via writer") (call w "close"))
          (is (= "via writer" (java.io.Reader/-read-all (new* "java.io.FileReader" f)))))))))
