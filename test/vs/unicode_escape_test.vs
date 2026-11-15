(ns unicode-escape-test
  "Malformed \\u escapes must be reader errors (register #42).

   Contract (Clojure's LispReader): a \\u escape is exactly four hex
   digits. Anything else — non-hex digits, fewer digits, a lone
   surrogate in a string — is a reader exception, never a silent
   misread as some other character. Before the fix, (read-string
   \"\\uZZZZ\") answered a NUL-containing string, a lone surrogate read
   as replacement garbage, and the char literal \\uZZZZ read as the
   char u with the digits dropped.

   The escape texts are built with (char 92) so this file itself never
   contains a literal bad escape. On a builder cut before the fix the
   malformed cases FAIL (they answer wrong values); on a builder
   carrying the fix they pass. Surrogate PAIRS keep combining — that
   behavior predates the fix and is pinned here as a control."
  (:require [clojure.test :refer [deftest testing is]]))

(def bs (str (char 92)))

(defn- read-outcome [text]
  (try {:value (read-string text)}
       (catch Throwable e {:error (ex-message e)})))

(deftest malformed-unicode-escapes-are-reader-errors
  (testing "non-hex digits in a string literal"
    (is (contains? (read-outcome (str "\"" bs "uZZZZ\"")) :error)))
  (testing "non-hex digits via read-string of a char literal"
    (is (contains? (read-outcome (str bs "uZZZZ")) :error)))
  (testing "fewer than four digits"
    (is (contains? (read-outcome (str "\"" bs "u004\"")) :error)))
  (testing "a lone high surrogate in a string"
    (is (contains? (read-outcome (str "\"" bs "uD83D\"")) :error)))
  (testing "a lone low surrogate in a string"
    (is (contains? (read-outcome (str "\"" bs "uDE00\"")) :error)))
  (testing "a high surrogate followed by a non-low escape"
    (is (contains? (read-outcome (str "\"" bs "uD83D" bs "u0041\"")) :error))))

(deftest well-formed-unicode-escapes-still-read
  (testing "BMP escape"
    (is (= {:value "A"} (read-outcome (str "\"" bs "u0041\"")))))
  (testing "a surrogate pair combines into the astral character"
    (is (= {:value (str (char 128512))}
           (read-outcome (str "\"" bs "uD83D" bs "uDE00\"")))))
  (testing "char literal escape"
    (is (= {:value \A} (read-outcome (str bs "u0041")))))
  (testing "a bare char u at a token end is still the char u"
    (is (= {:value \u} (read-outcome (str bs "u"))))))
