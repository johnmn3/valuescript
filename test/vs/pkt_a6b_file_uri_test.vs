(ns pkt-a6b-file-uri-test
  "UP1 packet A6b — java.io.File, java.net.URI, java.net.URL, java.nio.file.Path. The file-system half runs where
   the working directory holds tmp/ (the UP1 harness's scratch does; elsewhere it is skipped, never written):
     cd \"$(mktemp -d)\" && mkdir tmp && <worktree>/vs/bin/vs test pkt_a6b_file_uri"
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.io.File]
            [java.net.URI]
            [java.net.URL]
            [java.nio.file.Path]))

(defn- file
  ([a] (i/construct "java.io.File" a))
  ([a b] (i/construct "java.io.File" a b)))
(defn- uri [s] (i/construct "java.net.URI" s))
(defn- url [s] (i/construct "java.net.URL" s))
(defn- call [x m] (i/invoke x m))
(defn- call1 [x m a] (i/invoke x m a))
(defn- thrown [f] (try (f) :no-throw (catch :default e [(i/class-name-of e) (ex-message e)])))

(deftest file-pathnames
  (testing "the constructors normalize as UnixFileSystem does"
    (is (= ["a/b" "/" "" "a/b" "/b" "/b" "a/b" "c"]
           (mapv (fn [f] (call f "getPath"))
                 [(file "a//b/") (file "/") (file "") (file "a" "b") (file "/" "b") (file "" "b")
                  (file (file "a") "/b") (file nil "c")]))))
  (testing "getName / getParent / getParentFile"
    (is (= [["c.txt" "a/b"] ["a" "/"] ["" nil] ["a" nil] ["" nil]]
           (mapv (fn [p] [(call (file p) "getName") (call (file p) "getParent")]) ["a/b/c.txt" "/a" "/" "a" ""])))
    (is (= (file "a/b") (call (file "a/b/c") "getParentFile"))))
  (testing "absolute and canonical forms against user.dir /"
    (is (= ["/a/c" "/x" true false]
           [(call (file "a/./b/../c") "getCanonicalPath") (call (file "x") "getAbsolutePath")
            (call (file "/x/y") "isAbsolute") (call (file "x") "isAbsolute")])))
  (testing "statics, equality, ordering, hashCode (String.hashCode ^ 1234321)"
    (is (= ["/" ":" "/" ":"] [java.io.File/separator java.io.File/pathSeparator
                              java.io.File/separatorChar java.io.File/pathSeparatorChar]))
    (is (= (file "a") (file "a")))
    (is (= true (call1 (file "a") "equals" (file "a"))))
    (is (= -1 (call1 (file "a") "compareTo" (file "b"))))
    (is (= 1234416 (call (file "a") "hashCode")))
    (is (= "a/b" (call (file "a/b") "toString"))))
  (testing "toURI / toURL / File(URI)"
    (is (= "file:/tmp/x.txt" (call (call (file "/tmp/x.txt") "toURI") "toString")))
    (is (= "file:/tmp/a%20b" (call (call (file "/tmp/a b") "toURI") "toString")))
    (is (= ["file:/tmp/x.txt" "file"] (let [u (call (file "/tmp/x.txt") "toURL")] [(call u "toString") (call u "getProtocol")])))
    (is (= "/tmp/a b" (call (file (uri "file:/tmp/a%20b")) "getPath")))
    (is (= ["java.lang.IllegalArgumentException" "URI is not absolute"] (thrown (fn [] (file (uri "x"))))))
    (is (= ["java.lang.IllegalArgumentException" "URI scheme is not \"file\""] (thrown (fn [] (file (uri "http://e/x")))))))
  (testing "createTempFile refuses a short prefix"
    (is (= ["java.lang.IllegalArgumentException" "Prefix string \"ab\" too short: length must be at least 3"]
           (thrown (fn [] (java.io.File/createTempFile "ab" ".txt")))))))

(deftest file-system
  (let [t (try (java.io.File/createTempFile "a6b" ".txt") (catch :default e nil))]
    (if (nil? t)
      (println "SKIP file-system: no writable /tmp in the working directory")
      (do
        (testing "a temp file is created empty in /tmp"
          (is (= "/tmp" (call t "getParent")))
          (is (= [true true false 0] [(call t "exists") (call t "isFile") (call t "isDirectory") (call t "length")])))
        (testing "written through its path, it reads back"
          (spit (call t "getPath") "hello")
          (is (= [5 "hello"] [(call t "length") (slurp (call t "getPath"))])))
        (testing "the preopen root is a directory; a missing file is no file"
          (is (= [true true] [(call (file "/") "exists") (call (file "/") "isDirectory")]))
          (is (= [false 0] [(call (file "/tmp/a6b-no-such") "exists") (call (file "/tmp/a6b-no-such") "length")])))))))

(deftest uri-parsing
  (let [parts (fn [u] (mapv (fn [m] (call u m))
                            ["getScheme" "getAuthority" "getUserInfo" "getHost" "getPort" "getPath" "getQuery"
                             "getFragment" "isOpaque" "toString"]))]
    (testing "a server authority, escapes decoded by the getters"
      (is (= ["http" "user:pw@e.com:8080" "user:pw" "e.com" 8080 "/a/b c" "q=1" "frag" false
              "http://user:pw@e.com:8080/a/b%20c?q=1#frag"]
             (parts (uri "http://user:pw@e.com:8080/a/b%20c?q=1#frag"))))
      (is (= "/a/b%20c" (call (uri "http://e.com/a/b%20c") "getRawPath"))))
    (testing "opaque, registry-based and IPv6 authorities"
      (is (= ["mailto" nil nil nil -1 nil nil nil true "mailto:a@b.com"] (parts (uri "mailto:a@b.com"))))
      (is (= [nil "host_name"] [(call (uri "http://host_name/x") "getHost") (call (uri "http://host_name/x") "getAuthority")]))
      (is (= ["[::1]" 80] [(call (uri "http://[::1]:80/x") "getHost") (call (uri "http://[::1]:80/x") "getPort")])))
    (testing "a URI accessor decodes escape runs as UTF-8, malformed bytes replaced (c5884)"
      (is (= [[47 97 65533 65533 98] [47 65279 97]]
             [(mapv int (call (uri "/a%C0%AFb") "getPath")) (mapv int (call (uri "/%EF%BB%BFa") "getPath"))])))
    (testing "syntax errors carry the JDK's message and index"
      (is (= ["java.net.URISyntaxException" "Illegal character in path at index 1: a b"] (thrown (fn [] (uri "a b")))))
      (is (= "Malformed escape pair at index 13: http://e.com/%zz" (second (thrown (fn [] (uri "http://e.com/%zz"))))))
      (is (= "Expected scheme name at index 0: :x" (second (thrown (fn [] (uri ":x"))))))
      (is (= ["java.lang.IllegalArgumentException" "Illegal character in path at index 1: a b"]
             (thrown (fn [] (java.net.URI/create "a b"))))))
    (testing "resolve, normalize, relativize (RFC 2396 §5.2)"
      (is (= "http://a/b/g" (call (call1 (uri "http://a/b/c/d;p?q") "resolve" "../g") "toString")))
      (is (= "http://a/b/c/g?y" (call (call1 (uri "http://a/b/c/d;p?q") "resolve" "g?y") "toString")))
      (is (= "http://a/b/d/" (call (call (uri "http://a/b/c/./../d/") "normalize") "toString")))
      (is (= "c/d" (call (call1 (uri "http://a/b/") "relativize" (uri "http://a/b/c/d")) "toString"))))
    (testing "the component constructors quote what they must"
      (is (= "file:/tmp/a%20b" (call (i/construct "java.net.URI" "file" nil "/tmp/a b" nil) "toString")))
      (is (= "http://h:8/p?q#f" (call (i/construct "java.net.URI" "http" nil "h" 8 "/p" "q" "f") "toString"))))))

(deftest url-parsing
  (testing "protocol, host, port, file, ref"
    (let [u (url "http://u@example.com:81/a/b?q=1#r")]
      (is (= ["http" "example.com" 81 "/a/b" "q=1" "/a/b?q=1" "r" "u@example.com:81" "u" 80]
             (mapv (fn [m] (call u m)) ["getProtocol" "getHost" "getPort" "getPath" "getQuery" "getFile" "getRef"
                                        "getAuthority" "getUserInfo" "getDefaultPort"])))
      (is (= "http://u@example.com:81/a/b?q=1#r" (call u "toString")))))
  (testing "file: URLs keep no authority"
    (is (= ["file:/tmp/x" "" -1] (let [u (url "file:///tmp/x")] [(call u "toString") (call u "getHost") (call u "getPort")]))))
  (testing "no protocol, an unknown protocol"
    (is (= ["java.net.MalformedURLException" "no protocol: abc"] (thrown (fn [] (url "abc")))))
    (is (= ["java.net.MalformedURLException" "unknown protocol: xyz"] (thrown (fn [] (url "xyz://a"))))))
  (testing "toURI"
    (is (= "http://e.com/x" (call (call (url "http://e.com/x") "toURI") "toString")))))

(deftest paths
  (let [p (fn [s] (java.nio.file.Path/of s))]
    (is (= ["a/b" ["a" "b"] "b" "a" 2]
           (let [x (p "a/b")]
             [(call x "toString") (mapv (fn [y] (call y "toString")) (call x "iterator"))
              (call (call x "getFileName") "toString") (call (call x "getParent") "toString") (call x "getNameCount")])))
    (is (= "/a/c/d" (call (call (p "/a/b/../c/./d") "normalize") "toString")))
    (is (= "../c/d" (call (call1 (p "/a/b") "relativize" (p "/a/c/d")) "toString")))
    (is (= "/a/b/c" (call (call1 (p "/a/b") "resolve" "c") "toString")))
    (is (= [true false] [(call1 (p "/a/b") "startsWith" "/a") (call1 (p "/a/b") "startsWith" "/ab")]))
    (is (= (java.io.File/-make "a/b") (call (p "a/b") "toFile")))
    (is (= (p "a/b") (call (file "a/b") "toPath")))))
