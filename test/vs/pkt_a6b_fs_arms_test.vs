(ns pkt-a6b-fs-arms-test
  "UP1 packet A6b — java.io.File's file system through the program-runtime arms (wasi/path-filestat, path-read,
   path-write, path-create-directory, path-unlink-file, path-remove-directory, path-rename, path-readdir; commit
   b03bf5db). It runs where the builder carries the arms AND the working directory holds tmp/ (the UP1 harness's
   scratch does); elsewhere it prints a SKIP line and asserts nothing:
     cd \"$(mktemp -d)\" && mkdir tmp && VALUESCRIPT_PATH=<a chain's land>/valuescript.wasm \\
       <worktree>/vs/bin/vs test pkt_a6b_fs_arms"
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.io.File :as f]
            [java.io.FileInputStream]
            [java.io.FileOutputStream]))

(defn- file
  ([a] (i/construct "java.io.File" a))
  ([a b] (i/construct "java.io.File" a b)))
(defn- call
  ([x m] (i/invoke x m))
  ([x m a] (i/invoke x m a)))
(defn- thrown [g] (try (g) :no-throw (catch :default e [(i/class-name-of e) (ex-message e)])))

(defn- ready? []
  (and (f/-arms?) (= 3 (get (f/-hstat "/tmp") :type))))

(deftest arms
  (if (not (ready?))
    (println "SKIP fs-arms: the builder has no file-system arms, or the working directory has no tmp/")
    (let [d (call (java.io.File/createTempFile "a6bdir" "") "getPath")]
      (testing "stat: a regular file, a directory, a missing path"
        (is (= [true true false] [(call (file d) "exists") (call (file d) "isFile") (call (file d) "isDirectory")]))
        (is (= [true true] [(call (file "/tmp") "exists") (call (file "/tmp") "isDirectory")]))
        (is (= [false false 0 0] [(call (file "/tmp/a6b-none") "exists") (call (file "/tmp/a6b-none") "isFile")
                                  (call (file "/tmp/a6b-none") "length") (call (file "/tmp/a6b-none") "lastModified")]))
        (is (= true (> (call (file "/tmp") "lastModified") 1600000000000))))
      (testing "delete a file; mkdir, mkdirs, list, listFiles, delete a directory"
        (is (= [true false] [(call (file d) "delete") (call (file d) "exists")]))
        (is (= true (call (file d) "mkdir")))
        (is (= [true false] [(call (file d) "isDirectory") (call (file d) "mkdir")]))
        (is (= true (call (file (str d "/x/y")) "mkdirs")))
        (spit (str d "/a.txt") "A")
        (is (= ["a.txt" "x"] (vec (sort (call (file d) "list")))))
        (is (= [(str d "/a.txt")] (mapv (fn [g] (call g "getPath")) (filter (fn [g] (call g "isFile")) (call (file d) "listFiles")))))
        (is (= false (call (file d) "delete")))                      ;; not empty
        (is (= [true true] [(call (file (str d "/x/y")) "delete") (call (file (str d "/x")) "delete")])))
      (testing "renameTo, createNewFile, length"
        (is (= true (call (file (str d "/a.txt")) "renameTo" (file (str d "/b.txt")))))
        (is (= [false true 1] [(call (file (str d "/a.txt")) "exists") (call (file (str d "/b.txt")) "exists")
                               (call (file (str d "/b.txt")) "length")]))
        (is (= [true false] [(call (file (str d "/c.txt")) "createNewFile") (call (file (str d "/c.txt")) "createNewFile")])))
      (testing "the JDK's FileNotFoundException messages: missing, a directory read, a directory written, no parent"
        (is (= ["java.io.FileNotFoundException" (str d "/none (No such file or directory)")]
               (thrown (fn [] (i/construct "java.io.FileInputStream" (str d "/none"))))))
        (is (= ["java.io.FileNotFoundException" (str d " (Is a directory)")]
               (thrown (fn [] (i/construct "java.io.FileInputStream" d)))))
        (is (= ["java.io.FileNotFoundException" (str d " (Is a directory)")]
               (thrown (fn [] (i/construct "java.io.FileOutputStream" d)))))
        (is (= ["java.io.FileNotFoundException" (str d "/no/x.txt (No such file or directory)")]
               (thrown (fn [] (i/construct "java.io.FileOutputStream" (str d "/no/x.txt")))))))
      (testing "append writes through the arm"
        (let [o (i/construct "java.io.FileOutputStream" (str d "/b.txt") true)]
          (call o "write" "B")
          (call o "close"))
        (is (= "AB" (slurp (str d "/b.txt")))))
      (testing "a directory with entries cleans up"
        (is (= [true true true] [(call (file (str d "/b.txt")) "delete") (call (file (str d "/c.txt")) "delete")
                                 (call (file d) "delete")]))))))
