(ns replace-regex-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; sim-fixes-2 (d2c, F12): `clojure.string/replace` / `replace-first` on a REGEX — Matcher.replaceAll /
;; replaceFirst, which Clojure's are — over the program runtime's Pike VM: every match, `$n` group references and
;; `\` escapes in a string replacement, a fn replacement called with the match as re-groups answers it. Before
;; (MEASURED on the work's B0 builder, 2026-10-03 11:16 PM ET): `(str/replace "a1b22c" #"\d+" "-")` trapped
;; (rc 134: the regex reached the literal replace's string check) and `replace-first` was a named trip. Every
;; expected value below is what Clojure answers (babashka on this box, 2026-10-03).
;; The refusals inline their `try`: a zero-arg `#(…)` called through a parameter traps (ROW/miss-0 <- invoke/d0 <-
;; utility.apply-value-0) on every builder, B0 included — a defect of its own (d1's finding), not this file's subject.

(deftest replace-on-a-regex
  (is (= "a-b-c" (str/replace "a1b22c" #"\d+" "-")))
  (is (= "abc" (str/replace "abc" #"x" "-")))
  (is (= "-a-b-c-" (str/replace "abc" #"" "-")))
  (is (= "XbXX" (str/replace "baa" #"a*" "X")))
  (is (= "h_llo w_rld" (str/replace "héllo wörld" #"ö|é" "_"))))

(deftest group-references-in-a-string-replacement
  (is (= "a<1>b<2><2>c" (str/replace "a1b22c" #"(\d)" "<$1>")))
  (is (= "Smith John" (str/replace "John Smith" #"(\w+) (\w+)" "$2 $1")))
  (is (= "[]" (str/replace "x" #"(a)?x" "[$1]")))
  (is (= "a2" (str/replace "ab" #"(a)(b)" "$12")))
  (is (= "a$b" (str/replace "a.b" #"\." "\\$"))))

(deftest a-fn-replacement-receives-the-match
  (is (= "a[b]c" (str/replace "abc" #"b" (fn [m] (str "[" m "]")))))
  (is (= "1a2b" (str/replace "a1b2" #"([a-z])(\d)" (fn [[_ l d]] (str d l)))))
  (is (= "abbc" (str/replace-first "abc" #"(b)" (fn [[m g]] (str g g))))))

(deftest replace-first
  (is (= "a-b22c" (str/replace-first "a1b22c" #"\d+" "-")))
  (is (= "abc" (str/replace-first "abc" #"z" "-")))
  (is (= "baa" (str/replace-first "aaa" "a" "b")))
  (is (= "-abc" (str/replace-first "abc" "" "-"))))

(deftest a-string-match-stays-literal
  (is (= "a-b-c" (str/replace "a.b.c" "." "-")))
  (is (= "$1$1$1" (str/replace "aaa" "a" "$1"))))

;; the caught Throwable's message (UP1 A3: the JVM's class — IllegalArgumentException, IndexOutOfBoundsException, a
;; ClassCastException naming a wrong-kind operand — carrying the message; the message, or the operand, itself before)
(deftest bad-replacements-are-catchable
  (is (= "Illegal group reference: group index is missing" (try (str/replace "a" #"a" "$") :returned (catch :default e (ex-message e)))))
  (is (= "Illegal group reference" (try (str/replace "a" #"a" "$x") :returned (catch :default e (ex-message e)))))
  (is (= "No group 2" (try (str/replace "a" #"a" "$2") :returned (catch :default e (ex-message e)))))
  (is (= "character to be escaped is missing" (try (str/replace "a" #"a" "\\") :returned (catch :default e (ex-message e)))))
  (is (= "Invalid match arg: 7" (try (str/replace "a" 7 "b") :returned (catch :default e (ex-message e)))))   ;; Clojure's IAE
  (is (= "7" (try (str/replace "a" #"a" 7) :returned (catch :default e (ex-message e))))))
