;; D63 pkt_a1 pin (proposed): a nil begin to the by-name routed subs rows
;; (rt-text-subs2 / rt-text-subs3) throws the JDK's NullPointerException,
;; not the bounds fault. The corpus paths are already patched by the arity
;; lane; this pin covers the kernel rows lane 5 patched.
(ns pkt-a1-d63-test
  (:require [clojure.test :refer [deftest is]]))
(deftest d63-subs-nil-begin-throws-npe
  (is (thrown? NullPointerException (subs "abc" nil)))
  (is (thrown? NullPointerException (subs "abc" nil 2)))
  (is (thrown? NullPointerException (subs "abc" 0 nil))))
