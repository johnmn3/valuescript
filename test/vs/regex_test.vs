(ns regex-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Lane 5.5-3 NUMPRINT, STEP 0b: `re-find` `re-matches` `re-seq` over the program runtime's regex engine. UP1 C4
;; made that engine java.util.regex (program-runtime.wat's REGEX section; pkt_c4_regex_test.vs is its own pin), and
;; every expected value here is what Clojure answers on JDK 21 (re-checked with C4's oracle, 2026-10-06): the
;; features this file once pinned as refused are served, a syntax error is Pattern's PatternSyntaxException, and the
;; operands raise as Clojure's hints make them (a nil subject a NullPointerException, a non-regex pattern a
;; ClassCastException) — a string pattern and a nil subject answered before.

;; [:thrown m]: the raise's message; [:class c]: the raise's class
(defn- thrown [f]
  (try (do (f) [:returned]) (catch Exception e [:thrown (ex-message e)])))
(defn- thrown-class [f]
  (try (do (f) [:returned]) (catch Exception e [:class (:vs-type e)])))

(deftest re-find-shapes
  (is (= "bbb" (re-find #"b+" "aabbb")))
  (is (nil? (re-find #"x" "abc")))
  (is (= ["a" "a" nil] (re-find #"(a)(b)?" "ac")))
  (is (= "123" (re-find (re-pattern "\\d+") "ab123c")))
  (is (= "" (re-find #"" "abc")))
  (is (= "" (re-find #"^$" ""))))

(deftest re-matches-whole-input
  (is (= "aaa" (re-matches #"a+" "aaa")))
  (is (nil? (re-matches #"a+" "aab")))
  (is (= "ab" (re-matches #"a|ab" "ab")))
  (is (= ["me@host" "me" "host"] (re-matches #"(\w+)@(\w+)" "me@host"))))

(deftest re-seq-every-match
  (is (= ["1" "2" "3"] (re-seq #"\d" "a1b2c3")))
  (is (nil? (re-seq #"x" "abc")))
  (is (= ["" "aa" ""] (re-seq #"a*" "baa")))
  (is (= [["a1" "a" "1"] ["b2" "b" "2"]] (re-seq #"(\w)(\d)" "a1 b2")))
  (is (= ["é" "é"] (re-seq #"." "éé"))))

(deftest characters-not-bytes
  (is (= "é" (re-find #"." "é")))
  (is (nil? (re-find #"^..$" "é")))
  (is (= "é" (re-find #"[^a]" "aé")))
  (is (= "éé" (re-find #"é+" "xééy")))
  (is (= "é" (re-find #"\W" "aé")))
  (is (= "Aé" (re-find #"\x41é" "Aé"))))

(deftest quantifiers-groups-anchors
  (is (= "foo" (re-find #"\bfoo\b" "a foo b")))
  (is (nil? (re-find #"\bfoo\b" "afoob")))
  (is (= "oo" (re-find #"\Boo" "foo")))
  (is (= "aaa" (re-find #"a{2,3}" "aaaa")))
  (is (= "aa" (re-find #"a{2,3}?" "aaaa")))
  (is (nil? (re-find #"a{3}" "aa")))
  (is (= "aaaa" (re-find #"a{2,}" "aaaa")))
  (is (= "<a>" (re-find #"<.*?>" "<a><b>")))
  (is (= "<a><b>" (re-find #"<.*>" "<a><b>")))
  (is (= "abc" (re-find #"[a-c]+" "xxabcz")))
  (is (= "a.b" (re-find #"a\.b" "axb a.b")))
  (is (= "abab" (re-find #"(?:ab)+" "ababx")))
  (is (= ["abac" "a"] (re-find #"(a|b)*c" "abac")))
  (is (= "x-y" (re-find #"[\w-]+" "x-y")))
  (is (= "\t" (re-find #"\t" "a\tb"))))

;; a regex literal keeps its text raw — the reader decoded its escapes before, so `\d` reached no engine
(deftest literal-source-is-raw
  (is (= "a\\.b" (str #"a\.b")))
  (is (= "\\d+" (str #"\d+")))
  (is (= 4 (count (str #"\d\w")))))

;; linear time: the pattern that is exponential under backtracking answers at once (a pattern with no back
;; reference, look-around, atomic group or possessive quantifier runs on the Pike VM)
(deftest no-catastrophic-backtracking
  (is (nil? (re-find #"(a*)*b" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"))))

;; once refused here, each is served now — Java's answer
(deftest formerly-refused-features-are-javas
  (is (= ["aa" "a"] (re-find #"(a)\1" "aa")))
  (is (= "" (re-find #"(?=a)" "aa")))
  (is (nil? (re-find #"(?<!a)b" "ab")))
  (is (= ["a" "a"] (re-find #"(?<n>a)" "a")))
  (is (= "a" (re-find #"(?i)a" "a")))
  (is (= "a" (re-find #"\p{L}" "a")))
  (is (= "é" (re-find #"[é]" "é"))))

;; a syntax error is Pattern's PatternSyntaxException, its message Java's
(deftest syntax-errors-are-javas
  (is (= [:thrown "Dangling meta character '*' near index 2\na**\n  ^"] (thrown (fn [] (re-find #"a**" "a")))))
  (is (= [:thrown "Dangling meta character '*' near index 0\n*a\n^"] (thrown (fn [] (re-find #"*a" "a")))))
  (is (= [:thrown "Illegal repetition range near index 5\na{3,2}\n     ^"] (thrown (fn [] (re-find #"a{3,2}" "a")))))
  (is (= [:thrown "Unclosed group near index 2\n(a"] (thrown (fn [] (re-find #"(a" "a")))))
  (is (= [:thrown "Unmatched closing ')' near index 0\na)\n^"] (thrown (fn [] (re-find #"a)" "a")))))
  (is (= [:thrown "Unclosed character class near index 2\n[ab\n  ^"] (thrown (fn [] (re-find #"[ab" "a")))))
  (is (= [:thrown "Illegal/unsupported escape sequence near index 1\n\\q\n ^"] (thrown (fn [] (re-find #"\q" "q")))))
  (is (= [:thrown "Illegal character range near index 3\n[z-a]\n   ^"] (thrown (fn [] (re-find #"[z-a]" "a")))))
  (is (= [:thrown "Illegal repetition near index 2\na{"] (thrown (fn [] (re-find #"a{" "a{")))))
  (is (= [:class "java.util.regex.PatternSyntaxException"] (thrown-class (fn [] (re-find #"(a" "a"))))))

;; the operands as Clojure's hints take them; and a repetition bound past 1000 — once this file's one refusal, served
;; since L10 C11 (commit 92d9a3e8b5) as Pattern serves it: the counters loop, so a{2000} is nil on "a" and on 1,999
;; a's and takes 2,000 a's whole (Clojure on JDK 21; re-checked 2026-10-25 with babashka 1.13.226 over JDK 25's Pattern)
(deftest operands-and-a-bound-past-1000
  (is (= [:class "java.lang.NullPointerException"] (thrown-class (fn [] (re-find #"x" nil)))))
  (is (= [:class "java.lang.ClassCastException"] (thrown-class (fn [] (re-find "x" "x")))))
  (is (= [:class "java.lang.ClassCastException"] (thrown-class (fn [] (re-find 5 "a")))))
  (is (= [:class "java.lang.ClassCastException"] (thrown-class (fn [] (re-find #"a" 7)))))
  (is (= [:returned] (thrown (fn [] (re-find #"a{2000}" "a")))))
  (is (nil? (re-find #"a{2000}" "a")))
  (is (nil? (re-find #"a{2000}" (apply str (repeat 1999 "a")))))
  (is (= 2000 (count (re-find #"a{2000}" (apply str (repeat 2000 "a")))))))
