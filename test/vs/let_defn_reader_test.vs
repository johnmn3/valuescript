(ns let-defn-reader-test
  "A defn inside a top-level let defines its Var: a call by name reaches the fn, which closes over the let's locals,
   as Clojure's. And LispReader$StringReader reads VS's own *in* under with-in-str. K6: MEASURED before (scratchpad
   rec35/rec37): instaparse.cfg's `(let [string-reader …] (defn safe-read-string …))` left safe-read-string rootless,
   and its call tripped uncatchably on the name; the reader then refused *in* with \"No matching field found: read
   for class java.lang.Object\"."
  (:require [clojure.test :refer [deftest is]]))

(let [k 3]
  (defn ld-add [x] (+ x k))
  (defn ld-twice [x] (ld-add (ld-add x))))

(let [{:keys [a b]} {:a 10 :b 20}]
  (defn ld-sum [] (+ a b)))

(defn wrap-reader [reader] (fn [r s] (reader r s {} (java.util.LinkedList.))))

(let [string-reader (wrap-reader (clojure.lang.LispReader$StringReader.))]
  (defn safe-read-string [s] (with-in-str s (string-reader *in* nil))))

(deftest defn-in-let-defines-its-var
  (is (= 5 (ld-add 2)))
  (is (= 8 (ld-twice 2)))
  (is (= 5 ((var ld-add) 2)))
  (is (= 30 (ld-sum))))

(deftest string-reader-reads-with-in-str
  (is (= "ab" (safe-read-string "ab\"")))
  (is (= "a\nb" (safe-read-string "a\\nb\"")))
  (is (= "éA" (safe-read-string "é\\u0041\" tail")))
  (is (thrown? Exception (safe-read-string "abc"))))
