(ns pkt-a6c-regex-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.regex.Pattern]
            [java.util.regex.Matcher]
            [java.util.regex.PatternSyntaxException]))

;; UP1 A6c — java.util.regex (Pattern, Matcher, PatternSyntaxException) under A6-CONTRACT.md: a Pattern IS a
;; ValueScript regex value; the Matcher adapts the engine's own walk (re-seq / split / re-matches). Most of Pattern's
;; instance methods are called through the class registry here (pm, written before vs.interop/class-name-of answered
;; java.util.regex.Pattern for a regex value); regex-dispatch pins invoke on a regex itself. A Matcher is a map and
;; dispatches through invoke. Expected values are the JDK's.

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c))
  ([o m a b c d] (i/invoke o m a b c d)))
(defn pm [p m & args] (apply (i/find-method "java.util.regex.Pattern" m) p args))
(defn all-finds [m]
  (loop [out []]
    (if (inv m "find") (recur (conj out [(inv m "start") (inv m "end") (inv m "group")])) out)))

(deftest matcher-find
  (let [m (pm (java.util.regex.Pattern/compile "(\\d+)-(\\d+)") "matcher" "12-34 56-78")]
    (is (= true (inv m "find")))
    (is (= ["12-34" "12" "34" 0 5 3 2 2]
           [(inv m "group") (inv m "group" 1) (inv m "group" 2) (inv m "start") (inv m "end") (inv m "start" 2)
            (inv m "end" 1) (inv m "groupCount")]))
    (is (= true (inv m "find")))
    (is (= ["56-78" 6 11] [(inv m "group") (inv m "start") (inv m "end")]))
    (is (= false (inv m "find")))
    (is (= "No match found" (try (inv m "group") (catch :default e (ex-message e)))))
    (is (= "java.lang.IllegalStateException" (try (inv m "group") (catch :default e (i/class-name-of e))))))
  (testing "the walk past empty matches is Java's"
    (is (= [[0 0 ""] [1 4 "aaa"] [4 4 ""] [5 5 ""]] (all-finds (pm #"a*" "matcher" "baaac"))))
    (is (= [[0 0 ""] [1 1 ""] [2 2 ""]] (all-finds (pm #"" "matcher" "ab")))))
  (testing "a group that took no part: nil and -1"
    (let [m (pm #"(a)(b)?" "matcher" "xa")]
      (inv m "find")
      (is (= [nil -1 -1 1] [(inv m "group" 2) (inv m "start" 2) (inv m "end" 2) (inv m "start" 1)]))))
  (testing "find(int) restarts at the index"
    (let [m (pm #"aa" "matcher" "aaa")]
      (is (= [true 1 3] [(inv m "find" 1) (inv m "start") (inv m "end")]))))
  (testing "start before a match; a group past the count"
    (is (= "No match available" (try (inv (pm #"a" "matcher" "a") "start") (catch :default e (ex-message e)))))
    (let [m (pm #"(a)" "matcher" "a")]
      (inv m "find")
      (is (= "No group 2" (try (inv m "group" 2) (catch :default e (ex-message e))))))))

(deftest matcher-whole-and-replace
  (let [p (java.util.regex.Pattern/compile "(\\d+)-(\\d+)")]
    (is (= [true false true]
           [(inv (pm p "matcher" "12-34") "matches") (inv (pm p "matcher" "12-34x") "matches")
            (inv (pm p "matcher" "12-34x") "lookingAt")])))
  (is (= "a<1>b<2>" (inv (pm #"\d" "matcher" "a1b2") "replaceAll" "<$0>")))
  (is (= "1ab2" (inv (pm #"(\w)(\d)" "matcher" "a1b2") "replaceFirst" "$2$1")))
  (is (= "a\\$b\\\\c" (java.util.regex.Matcher/quoteReplacement "a$b\\c")))
  (is (= "java.util.regex.Matcher[pattern=(\\d+)-(\\d+) region=0,11 lastmatch=]"
         (inv (pm (java.util.regex.Pattern/compile "(\\d+)-(\\d+)") "matcher" "12-34 56-78") "toString")))
  (is (= 1 (inv (pm #"(?:a)(b)[(]\(c\)" "matcher" "") "groupCount"))))

(deftest patterns
  (testing "compile answers a regex value the core regex fns take"
    (is (= "12" (re-find (java.util.regex.Pattern/compile "\\d+") "ab12")))
    (is (= "x+" (pm #"x+" "pattern")))
    (is (= 0 (pm #"x+" "flags"))))
  (testing "quote is the JDK's text; compile reads \\Q…\\E and LITERAL"
    (is (= "\\Qa.b\\E" (java.util.regex.Pattern/quote "a.b")))
    (is (= "\\Qx\\E\\\\E\\Qy\\E" (java.util.regex.Pattern/quote "x\\Ey")))
    (is (= "a.b" (re-find (java.util.regex.Pattern/compile (java.util.regex.Pattern/quote "a.b")) "xa.bx")))
    (is (= "a.b" (re-find (java.util.regex.Pattern/compile "a.b" java.util.regex.Pattern/LITERAL) "aXb a.b")))
    (is (= ["a.b" 16] [(pm (java.util.regex.Pattern/compile "a.b" 16) "pattern")
                       (pm (java.util.regex.Pattern/compile "a.b" 16) "flags")])))
  (testing "flags become the inline group the engine reads; an unknown bit is refused"
    (is (= "(?i)a" (str (java.util.regex.Pattern/compile "a" java.util.regex.Pattern/CASE_INSENSITIVE))))
    (is (= "a" (pm (java.util.regex.Pattern/compile "a" 2) "pattern")))
    (is (= 2 (pm (java.util.regex.Pattern/compile "a" 2) "flags")))
    (is (= "Unknown flag 0x400" (try (java.util.regex.Pattern/compile "a" 1024) (catch :default e (ex-message e))))))
  (testing "matches, split"
    (is (= [true false] [(java.util.regex.Pattern/matches "\\d+" "123") (java.util.regex.Pattern/matches "\\d+" "123a")]))
    (is (= ["a" "b" "" "c"] (pm #"," "split" "a,b,,c,,")))
    (is (= ["a" "b" "" "c" "" ""] (pm #"," "split" "a,b,,c,," -1)))
    (is (= ["a" "b,c"] (pm #"," "split" "a,b,c" 2))))
  (testing "asPredicate is a java.util.function.Predicate"
    (is (= [true false true]
           [(inv (pm #"x" "asPredicate") "test" "axb") (inv (pm #"x" "asPredicate") "test" "ab")
            (inv (inv (pm #"x" "asPredicate") "negate") "test" "ab")]))))

(deftest regex-dispatch
  (testing "a ValueScript regex is a java.util.regex.Pattern: (.m re …) reaches Pattern's methods through invoke"
    (is (= "java.util.regex.Pattern" (i/class-name-of #"a")))
    (is (= ["a+" ["x" "y"] true "22"]
           [(inv #"a+" "pattern") (inv #"," "split" "x,y") (inv (inv #"\d+" "matcher" "a22") "find")
            (let [m (inv #"\d+" "matcher" "a22")] (inv m "find") (inv m "group"))]))))

(deftest syntax-errors
  (testing "compile refuses a syntax error at once, as a PatternSyntaxException (an IllegalArgumentException)"
    (let [e (try (java.util.regex.Pattern/compile "[b-a]") (catch :default e e))]
      (is (= "java.util.regex.PatternSyntaxException" (i/class-name-of e)))
      (is (= true (i/instance-of? "java.lang.IllegalArgumentException" e)))
      ;; the JDK's index and message (UP1 C4: the engine's own PatternSyntaxException, raised by re-pattern; the shim's
      ;; index -1 and its index-less message before)
      (is (= ["Illegal character range" 3 "[b-a]" "Illegal character range near index 3\n[b-a]\n   ^"]
             [(inv e "getDescription") (inv e "getIndex") (inv e "getPattern") (ex-message e)])))
    (is (= "Unclosed group near index 3\n(ab" (try (java.util.regex.Pattern/compile "(ab") (catch :default e (ex-message e)))))
    (is (= "Unmatched closing ')' near index 1\nab)\n ^" (try (java.util.regex.Pattern/compile "ab)") (catch :default e (ex-message e))))))
  (testing "the JDK's message with an index: a caret under it"
    (is (= "Dangling meta character '*' near index 0\n*a\n^"
           (ex-message (i/construct "java.util.regex.PatternSyntaxException" "Dangling meta character '*'" "*a" 0))))
    (is (= "Illegal character range near index 3\n[b-a]\n   ^"
           (ex-message (java.util.regex.PatternSyntaxException/-new "Illegal character range" "[b-a]" 3))))))
