;; gaps: RAM-05 · constraints: C15
(ns carried-name-test
  "RAM-05, C15 — the launcher's \"already carried by the artifact\" test matches a whole namespace name.

   Before: `grep -aqF -- \"a/\"` over the artifact's symbol table matched inside any key that ends in `a` (`vs.x.data/…`),
   so the one-letter namespace `a` read as carried by the compiler and was never composed (`No such namespace: a`).
   VSv1 resolved any namespace name (`loader.js:488-500@1b37d45e`). The fixture `a.clj` lies beside this file."
  (:require [clojure.test :refer [deftest is]]
            [a]))

(deftest one-letter-namespace-composes
  (is (= 42 (a/f))))
