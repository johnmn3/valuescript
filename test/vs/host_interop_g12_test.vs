(ns host-interop-g12-test
  "HI-G12 — console.log / js/console (MISSING, replaced; inherent-ish).

  VSv1: println -> console.log; js/console.log/warn/error directly available.
  VSv2: println/print -> WASI fd_write on stdout; no console object.

  HI-G12-01 (js/console absent) is in hi_repl_refusals_test.vs."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g12-02-println-to-stdout-fd-write
  (testing "println writes the string plus newline (via WASI fd_write on fd 1)"
    (is (= "hello\n" (with-out-str (println "hello"))))
    (is (= "1\n" (with-out-str (println 1))))))

(deftest hi-g12-03-print-no-newline
  (testing "print writes with no trailing newline and no separator"
    (is (= "ab" (with-out-str (print "a") (print "b"))))
    (is (= "" (with-out-str (print))))))
