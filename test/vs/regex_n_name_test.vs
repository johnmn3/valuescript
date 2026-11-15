(ns regex-n-name-test
  ";; \\N{name} (L10 remainder; Decided 2026-10-13: provide it — Clojure allows it and the rest of
   ;; the regex API is provided). The character of its Unicode name, resolved as the JVM's
   ;; Character.codePointOf resolves it — the map the JDK 21 runtime holds (34,887 names: every formal
   ;; name and the control characters' names), case-insensitively, leading and trailing spaces trimmed.
   ;; The JVM derives no Hangul-syllable or CJK-ideograph names for \\N, so those are refused here too,
   ;; and any name the map does not hold is Pattern's \"Unknown character name [<name>]\"."
  (:require [clojure.test :refer [deftest is testing]]
            [java.util.regex.PatternSyntaxException]))

(defn- rp [s] (re-pattern s))
(defn- msg [f] (try (f) :no-throw (catch Throwable t (ex-message t))))

(deftest nname-is-the-character
  (is (= "a" (re-find (rp "\\N{LATIN SMALL LETTER A}") "xa")))
  (is (nil? (re-find (rp "\\N{LATIN SMALL LETTER A}") "xb")))
  (is (= "é" (re-find (rp "\\N{LATIN SMALL LETTER E WITH ACUTE}") "aé")))
  (is (= "☃" (re-find (rp "\\N{SNOWMAN}") "x☃")))
  (is (nil? (re-find (rp "\\N{SNOWMAN}") "ab")))
  (is (= "1" (re-find (rp "\\N{DIGIT ONE}") "a1"))))

(deftest nname-case-and-trim
  (is (= "a" (re-find (rp "\\N{latin small letter a}") "xa")))
  (is (= "a" (re-find (rp "\\N{Latin Small Letter A}") "xa")))
  (is (= "a" (re-find (rp "\\N{  LATIN SMALL LETTER A  }") "xa"))))

(deftest nname-in-class-quantified-alternation
  (is (= "☃" (re-find (rp "[\\N{SNOWMAN}x]") "☃")))
  (is (= "x" (re-find (rp "[\\N{SNOWMAN}x]") "x")))
  (is (nil? (re-find (rp "[\\N{SNOWMAN}x]") "y")))
  (is (= "m" (re-find (rp "[\\N{LATIN SMALL LETTER A}-z]") "m")))
  (is (= "☃☃☃" (re-find (rp "\\N{SNOWMAN}+") "a☃☃☃b")))
  (is (= "a" (re-find (rp "\\N{SNOWMAN}|\\N{LATIN SMALL LETTER A}") "xa"))))

(deftest nname-control-names
  (is (= (str (char 0)) (re-find (rp "\\N{NULL}") (str (char 0)))))
  (is (= (str (char 7)) (re-find (rp "\\N{BEL}") (str (char 7)))))
  (is (= (str (char 8)) (re-find (rp "\\N{BACKSPACE}") (str (char 8)))))
  (is (= (str (char 10)) (re-find (rp "\\N{LINE FEED (LF)}") (str (char 10)))))
  (is (= (str (char 128276)) (re-find (rp "\\N{BELL}") (str (char 128276))))))

(deftest nname-unknown-is-patterns-error
  (is (thrown? java.util.regex.PatternSyntaxException (rp "\\N{NO SUCH CHARACTER NAME}")))
  (is (= (str "Unknown character name [NO SUCH CHARACTER NAME] near index 25\n"
              "\\N{NO SUCH CHARACTER NAME}\n" (apply str (repeat 25 " ")) "^")
         (msg #(rp "\\N{NO SUCH CHARACTER NAME}"))))
  (is (thrown? java.util.regex.PatternSyntaxException (rp "\\N{}")))
  (is (thrown? java.util.regex.PatternSyntaxException (rp "\\N{HANGUL SYLLABLE GA}")))
  (is (thrown? java.util.regex.PatternSyntaxException (rp "\\N{CJK UNIFIED IDEOGRAPH-4E00}")))
  (is (thrown? java.util.regex.PatternSyntaxException (rp "\\N{LATIN  SMALL LETTER A}"))))
