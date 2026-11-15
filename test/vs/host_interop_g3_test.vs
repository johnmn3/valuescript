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
    (is (= "baa" (.replace "aaa" "a" "b")))))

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
