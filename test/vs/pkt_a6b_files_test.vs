(ns pkt-a6b-files-test
  "UP1 packet A6b — java.nio.file.Paths and java.nio.file.Files. Paths/get and Files/list are statics named like core
   fns: called beside core get / list in one program, each answers its own (the coordinator's link fix, 50e4a5db, on a
   builder that carries it). Files' file operations run through java.io.File's host layer where the builder carries
   the file-system arms AND the working directory holds tmp/ (the UP1 harness's scratch does); elsewhere that half
   prints a SKIP line:
     cd \"$(mktemp -d)\" && mkdir tmp && VALUESCRIPT_PATH=<builder>/valuescript.wasm \\
       <worktree>/vs/bin/vs test pkt_a6b_files"
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as s]
            [vs.interop :as i]
            [java.io.File :as f]
            [java.net.URI]
            [java.nio.charset.Charset]
            [java.nio.file.Path]
            [java.nio.file.Paths]
            [java.nio.file.Files]
            [java.nio.file.StandardOpenOption]
            [java.nio.file.StandardCopyOption])
  (:import [java.nio.file Files Paths]))

(defn- call
  ([x m] (i/invoke x m))
  ([x m a] (i/invoke x m a)))
(defn- path-str [x] (call x "toString"))
(defn- file-name [x] (path-str (call x "getFileName")))
(defn- thrown [g] (try (g) :no-throw (catch :default e [(i/class-name-of e) (ex-message e)])))
(defn- ready? [] (and (f/-arms?) (= 3 (get (f/-hstat "/tmp") :type))))

(deftest core-names-beside-the-statics
  (testing "Paths/get answers Paths"
    (is (= ["a/b" "a/b/c" "/x/y" "" "a/b"]
           (mapv path-str [(java.nio.file.Paths/get "a/b") (java.nio.file.Paths/get "a" ["b" "c"])
                           (java.nio.file.Paths/get "/x//y/") (java.nio.file.Paths/get "")
                           (java.nio.file.Paths/get "a" ["" "b"])])))
    (is (= (java.nio.file.Path/of "a/b") (java.nio.file.Paths/get "a/b")))
    (is (= "sun.nio.fs.UnixPath" (i/class-name-of (java.nio.file.Paths/get "a"))))
    (is (i/instance-of? "java.nio.file.Path" (java.nio.file.Paths/get "a"))))
  (testing "core get, in the same program"
    (is (= 1 (get {:a 1} :a)))
    (is (= :d (get {} :x :d)))
    (is (= 7 (get [5 6 7] 2)))
    (is (= 1 (clojure.core/get {:a 1} :a)))
    (is (= 1 (:a {:a 1})))
    (is (= [1 nil] (mapv (fn [k] (get {:a 1} k)) [:a :b])))
    (is (= [1] (map get [{:a 1}] [:a]))))
  (testing "core list, in the same program as Files/list"
    (is (= '(1 2) (list 1 2)))
    (is (= () (list)))
    (is (list? (list 1)))
    (is (= [3 '(3 2 1)] [(count (list 1 2 3)) (reverse (list 1 2 3))]))
    (is (= '(1 2) (apply list [1 2]))))
  (testing "Files/list answers the JDK's exception for a missing directory"
    (is (= (if (f/-arms?)
             ["java.nio.file.NoSuchFileException" "/a6b-no-such-dir"]
             ["java.nio.file.FileSystemException" "/a6b-no-such-dir: Function not implemented"])
           (thrown (fn [] (java.nio.file.Files/list "/a6b-no-such-dir")))))))

;; (no .toString here: the launcher's method rule loads every file holding a method's name, and nearly every shim
;; holds "toString")
(deftest the-java-spelling
  (testing "Paths/get and Files/isSameFile through the :import, beside core get / list"
    (let [p (Paths/get "a" ["b" "c.txt"])]
      (is (= (java.nio.file.Paths/get "a/b/c.txt") p))
      (is (= [(java.nio.file.Paths/get "c.txt") (java.nio.file.Paths/get "a/b") 3]
             [(.getFileName p) (.getParent p) (.getNameCount p)]))
      (is (= [true false] [(.startsWith p "a/b") (.startsWith "a/b" "x")]))
      (is (= [1 '(1)] [(get {:k 1} :k) (list 1)])))
    (is (= [true false] [(Files/isSameFile "a/../b" "b") (Files/isSameFile "a" "b")]))))

(deftest file-and-path-conversions
  (testing "toPath / toFile; toUri of a path that is not there (no trailing /)"
    (is (= (java.nio.file.Paths/get "a/b") (call (i/construct "java.io.File" "a/b") "toPath")))
    (is (= (i/construct "java.io.File" "a/b") (call (java.nio.file.Paths/get "a/b") "toFile")))
    (is (= "file:///a6b-none/x%20y" (path-str (call (java.nio.file.Paths/get "/a6b-none/x y") "toUri"))))))

(deftest files-on-the-file-system
  (if (not (ready?))
    (println "SKIP files: the builder has no file-system arms, or the working directory has no tmp/")
    (let [d  (path-str (java.nio.file.Files/createTempDirectory "a6bfiles" nil))
          p  (fn [nm] (java.nio.file.Paths/get d [nm]))
          a  (p "a.txt")
          RE [java.nio.file.StandardCopyOption/REPLACE_EXISTING]
          AP [java.nio.file.StandardOpenOption/APPEND]
          u8 (java.nio.charset.Charset/forName "UTF-8")]
      (testing "a temp directory, and the tests of a path"
        (is (s/starts-with? d "/tmp/a6bfiles"))
        (is (= [true false true false] [(java.nio.file.Files/exists d) (java.nio.file.Files/notExists d)
                                        (java.nio.file.Files/isDirectory d) (java.nio.file.Files/isRegularFile d)]))
        (is (= [false true] [(java.nio.file.Files/exists a) (java.nio.file.Files/notExists a)]))
        (is (= (str "file://" d "/") (path-str (call (java.nio.file.Paths/get d) "toUri")))))
      (testing "writeString / readString / size / readAllLines / lines / readAllBytes"
        (is (= a (java.nio.file.Files/writeString a "héllo\nworld\n" nil)))
        (is (= "héllo\nworld\n" (java.nio.file.Files/readString a)))
        (is (= [13 true false] [(java.nio.file.Files/size a) (java.nio.file.Files/isRegularFile a)
                                (java.nio.file.Files/isDirectory a)]))
        (is (= ["héllo" "world"] (java.nio.file.Files/readAllLines a)))
        (is (= ["héllo" "world"] (vec (java.nio.file.Files/lines a))))
        (let [bs (java.nio.file.Files/readAllBytes a)] (is (= [13 [104 -61 -87]] [(count bs) (subvec (vec bs) 0 3)]))))
      (testing "write: lines in a charset, a byte[], APPEND"
        (let [b (p "b.txt")]
          (java.nio.file.Files/write b ["x" "y"] u8 nil)
          (is (= "x\ny\n" (java.nio.file.Files/readString b)))
          (java.nio.file.Files/write b [104 105] nil)
          (is (= "hi" (java.nio.file.Files/readString b)))
          (java.nio.file.Files/write b [33] AP)
          (java.nio.file.Files/writeString b "?" AP)
          (is (= "hi!?" (java.nio.file.Files/readString b)))))
      (testing "copy and move, and the exceptions they answer"
        (let [b (p "b.txt") c (p "c.txt") e (p "e.txt")]
          (is (= c (java.nio.file.Files/copy a c nil)))
          (is (= "héllo\nworld\n" (java.nio.file.Files/readString c)))
          (is (= ["java.nio.file.FileAlreadyExistsException" (path-str c)]
                 (thrown (fn [] (java.nio.file.Files/copy a c nil)))))
          (is (= c (java.nio.file.Files/copy b c RE)))
          (is (= "hi!?" (java.nio.file.Files/readString c)))
          (is (= e (java.nio.file.Files/move c e nil)))
          (is (= [false true] [(java.nio.file.Files/exists c) (java.nio.file.Files/exists e)]))
          (is (= ["java.nio.file.FileAlreadyExistsException" (path-str b)]
                 (thrown (fn [] (java.nio.file.Files/move e b nil)))))
          (is (= ["java.nio.file.NoSuchFileException" (path-str c)]
                 (thrown (fn [] (java.nio.file.Files/move c b RE)))))))
      (testing "directories: createDirectory, createDirectories, list, walk, newDirectoryStream"
        (let [sub (p "sub")]
          (is (= sub (java.nio.file.Files/createDirectory sub)))
          (is (= ["java.nio.file.FileAlreadyExistsException" (path-str sub)]
                 (thrown (fn [] (java.nio.file.Files/createDirectory sub)))))
          (is (= (p "sub/x/y") (java.nio.file.Files/createDirectories (p "sub/x/y"))))
          (is (java.nio.file.Files/isDirectory (p "sub/x/y")))
          (is (= ["a.txt" "b.txt" "e.txt" "sub"] (vec (sort (map file-name (java.nio.file.Files/list d))))))
          (is (= ["a.txt" "b.txt" "e.txt" "sub"] (vec (sort (map file-name (Files/list d))))))
          (is (= ["java.nio.file.NotDirectoryException" (path-str a)]
                 (thrown (fn [] (java.nio.file.Files/list a)))))
          (is (= [(str d "/sub") (str d "/sub/x") (str d "/sub/x/y")] (mapv path-str (java.nio.file.Files/walk sub))))
          (is (= ["a.txt" "b.txt" "e.txt"]
                 (vec (sort (map file-name (call (java.nio.file.Files/newDirectoryStream d "*.txt") "iterator"))))))))
      (testing "readers, writers and streams over a path"
        (let [w (java.nio.file.Files/newBufferedWriter (p "w.txt") nil)]
          (call w "write" "line one")
          (call w "newLine")
          (call w "write" "line two")
          (call w "close"))
        (let [r (java.nio.file.Files/newBufferedReader (p "w.txt"))]
          (is (= ["line one" "line two" nil] [(call r "readLine") (call r "readLine") (call r "readLine")]))
          (call r "close"))
        (let [o (java.nio.file.Files/newOutputStream (p "w.txt") AP)]
          (call o "write" 33)
          (call o "close"))
        (is (= "line one\nline two!" (java.nio.file.Files/readString (p "w.txt")))))
      (testing "createFile, delete, deleteIfExists, and their exceptions"
        (let [n (p "n.txt")]
          (is (= n (java.nio.file.Files/createFile n)))
          (is (= 0 (java.nio.file.Files/size n)))
          (is (= ["java.nio.file.FileAlreadyExistsException" (path-str n)]
                 (thrown (fn [] (java.nio.file.Files/createFile n)))))
          (is (nil? (java.nio.file.Files/delete n)))
          (is (= ["java.nio.file.NoSuchFileException" (path-str n)]
                 (thrown (fn [] (java.nio.file.Files/delete n)))))
          (is (= false (java.nio.file.Files/deleteIfExists n)))
          (is (= ["java.nio.file.DirectoryNotEmptyException" (path-str (p "sub"))]
                 (thrown (fn [] (java.nio.file.Files/delete (p "sub"))))))))
      (testing "readString refuses malformed input"
        (java.nio.file.Files/write (p "m.txt") [97 -1 98] nil)
        (is (= ["java.nio.charset.MalformedInputException" "Input length = 1"]
               (thrown (fn [] (java.nio.file.Files/readString (p "m.txt")))))))
      (testing "clean up"
        (doseq [x ["sub/x/y" "sub/x" "sub" "a.txt" "b.txt" "e.txt" "w.txt" "m.txt"]]
          (java.nio.file.Files/delete (p x)))
        (is (= [] (vec (java.nio.file.Files/list d))))
        (java.nio.file.Files/delete d)
        (is (= false (java.nio.file.Files/exists d)))))))
