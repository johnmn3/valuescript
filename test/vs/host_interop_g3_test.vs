(ns host-interop-g3-test
  "HI-G3 — .method / .prop interop on host objects (MISSING / PARTIAL, port gap).

  VSv1: any method, any arity, on any JS object. VSv2: only the host-served
  closed set keeps its host leg — 16 names (vs/src/vs/analyzer_scope.vs:535-541).

  The 13 string methods are pinned below. (.count c) (.nth v i) (.get m k) on a
  collection answer Clojure's count/nth/get (L15 C7, hi_collection_methods_test.vs);
  a served name at an arity the host leg does not serve is Clojure's reflective
  IllegalArgumentException (L15 C5, hi_method_arity_test.vs). HI-G3-03 (a text read
  of three files) is retired: vs/scripts/check-js-roster and the launcher read the
  HOST-SERVED block, and ground.json's h.c rows are the bake's."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as s]))

(defn- thrown [g]
  (try (g) (catch :default e [:threw (ex-message e)])))

(deftest hi-g3-01-host-served-set-keeps-host-leg
  (testing "string methods answer the documented values"
    (is (= "abc" (.toLowerCase "ABC")))
    (is (= 98 (.charCodeAt "abc" 1)))
    (is (= 1 (.indexOf "abc" "b")))
    (is (= "bc" (.substring "abc" 1)))
    (is (= "ab" (.substring "abc" 0 2)))
    (is (true? (.includes "abc" "b")))
    (is (true? (.startsWith "ab" "a")))
    (is (true? (.endsWith "ab" "b")))
    (is (= "ab" (.slice "abc" 0 2)))
    (is (= "bc" (.slice "abc" 1)))
    (is (= \c (.charAt "abc" 2)))
    (is (= 2 (.lastIndexOf "aba" "a")))
    (is (= "bbb" (.replace "aaa" "a" "b")))))

;; String.replace is Java's in a program of the language: every occurrence, literally. Until release B it was the host
;; leg's, JavaScript's: the first occurrence, `$&` read as the match (.replace "aba" "a" "c" -> "cba"). Every value
;; below but the two that take a string and a char together is what Clojure 1.12.0 answered, 2026-12-25; a .cljs program
;; keeps JavaScript's (test/cljs/js_string_test.cljs).
(defn- threw [g] (try (g) (catch Throwable e [(:vs-type e) (ex-message e)])))
(deftest hi-g3-04-replace-is-javas
  (testing "every occurrence, strings and chars"
    (is (= "cbc" (.replace "aba" "a" "c")))
    (is (= "cbc" (.replace "aba" \a \c)))
    (is (= "ba" (.replace "aaa" "aa" "b")))
    (is (= "a/b/c" (.replace "a.b.c" "." "/")))
    (is (= "aba" (.replace "aba" "x" "c")))
    (is (= "aöa" (.replace "äöä" "ä" "a")))
    (is (= ["" "b"] (mapv (fn [s] (.replace s "a" "")) ["aa" "ba"]))))
  (testing "a compound receiver and nested calls"
    (is (= "W-K-W" (.replace (.replace (str "w-" "k-w") "w" "W") "k" "K")))
    (is (= "xbx" (.replace "aba" (.replace "b" "b" "a") (.replace "yy" "yy" "x")))))
  (testing "the replacement is literal"
    (is (= "$1&$&b$1&$&" (.replace "aba" "a" "$1&$&")))
    (is (= "$$" (.replace "aa" "a" "$"))))
  (testing "an empty target stands at every char and at both ends"
    (is (= "-a-b-a-" (.replace "aba" "" "-")))
    (is (= "-" (.replace "" "" "-"))))
  (testing "a string and a char together, which Clojure refuses, are taken as before"
    (is (= "cbc" (.replace "aba" \a "c")))
    (is (= "cbc" (.replace "aba" "a" \c))))
  (testing "what is no text is refused by name"
    (is (= ["java.lang.NullPointerException"
            "Cannot invoke \"java.lang.CharSequence.toString()\" because \"target\" is null"]
           (threw (fn [] (.replace "aba" nil "b")))))
    (is (= ["java.lang.NullPointerException"
            "Cannot invoke \"java.lang.CharSequence.toString()\" because \"replacement\" is null"]
           (threw (fn [] (.replace "aba" "a" nil)))))
    (is (= ["java.lang.NullPointerException" "Cannot invoke \"Object.getClass()\" because \"target\" is null"]
           (threw (fn [] (.replace nil "a" "b")))))
    (is (= ["java.lang.IllegalArgumentException"
            "No matching method replace found taking 2 args for class java.lang.String"]
           (threw (fn [] (.replace "aba" #"a" "b")))
           (threw (fn [] (.replace "aba" :a "b")))
           (threw (fn [] (.replace "aba" 97 98)))))
    (is (= ["java.lang.IllegalArgumentException"
            "No matching method replace found taking 2 args for class clojure.lang.Keyword"]
           (threw (fn [] (.replace :k "a" "b")))))))

(deftest hi-g3-02-method-3-args-named-throw
  (testing "a 3-arg method call is refused with a named throw (not silent nil, not a trap)"
    (let [r (thrown (fn [] ((fn [o] (.m o 1 2 3)) "abc")))]
      (is (= :threw (first r)))
      (is (s/includes? (second r) "m"))
      (is (s/includes? (second r) "3 args")))))

(deftest hi-g3-04-open-method-call-inherent-absence
  (testing "an unserved method is refused, never dispatched, never silent nil"
    (let [r (thrown (fn [] (.frobnicate "abc" 1)))]
      (is (= :threw (first r)))
      (is (s/includes? (second r) "frobnicate")))))
