;; vs-test-timeout: 120
(ns l10.regex-char-class-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L10 C21 — Java's `\s` is [ \t\n\x0B\f\r] (the ASCII space included); U+00A0 does not match, unlike JS.
;; Oracle: babashka 1.13.225 (JDK 25 Pattern): (re-find #"\s" " ") => " ", (re-find #"\s" (str (char 160))) => nil.

(deftest c21-s-class-is-javas
  (is (= [" " "\t" nil]
         [(re-find #"\s" " ") (re-find #"\s" "\t") (re-find #"\s" (str (char 160)))])))
