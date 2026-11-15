;; vs-test-timeout: 300
(ns l10.regex-refusals-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; L10 C7-C14 (numstr-06) — every construct the regex engine used to REFUSE with UnsupportedOperationException is served
;; with java.util.regex's answer: \G, \X, \N{name}, \b{g}, a repetition bound past 1000, Unicode script properties
;; (\p{IsLatin} \p{sc=…} \p{script=…}), block properties (\p{InGreek} \p{blk=…}), and CANON_EQ (?c) over a class / property.
;; No ruling refuses any of them; the dialect is java.util.regex (vs/docs/semantics.md "Regex dialect").
;; Oracle: babashka 1.13.225 over JDK 25's Pattern (the L10 plan R15); the engine
;; targets Java 21 / Unicode 15.0 and no test character changed script, block or name between 15.0 and 16.0.
;; Fails today with `UnsupportedOperationException: Unsupported by this regex engine: …` (R6).
;; Every pattern is compiled through (re-pattern "…") INSIDE its deftest: a regex literal in a fn body is compiled when
;; the program loads, so one still-refused construct would wall the whole file instead of failing its own deftest.

(defn rp [s] (re-pattern s))

(deftest c7-G-anchors-at-the-search-start
  (is (= ["abc" ["a" "a"] nil]
         [(re-find (rp "\\Gabc") "abc") (vec (re-seq (rp "\\Ga") "aab")) (re-find (rp "\\Gb") "ab")])))

(deftest c8-X-is-a-grapheme-cluster
  (is (= [2 [2 1 1]]
         (let [s (str "e" (char 769) "ab")]
           [(count (re-find (rp "\\X") s)) (mapv count (re-seq (rp "\\X") s))]))))

(deftest c9-N-name-is-the-character
  (is (= ["a" "é"]
         [(re-find (rp "\\N{LATIN SMALL LETTER A}") "xa")
          (re-find (rp "\\N{LATIN SMALL LETTER E WITH ACUTE}") "aé")]))
  (is (thrown? java.util.regex.PatternSyntaxException (rp "\\N{NO SUCH CHARACTER NAME}"))))

(deftest c10-b-g-is-a-grapheme-boundary
  (is (= [2 1 1]
         (mapv count (str/split (str "e" (char 769) "ab") (rp "\\b{g}"))))))

(deftest c11-repetition-bound-past-1000
  (is (= [1001 1200]
         [(count (re-find (rp "a{1001}") (apply str (repeat 1001 "a"))))
          (count (re-find (rp "a{2,1500}") (apply str (repeat 1200 "a"))))])))

(deftest c12-script-properties
  (is (= ["abc" "α" "abc" "αβ" "α"]
         [(re-find (rp "\\p{IsLatin}+") "abcα")
          (re-find (rp "\\p{IsGreek}") "xα")
          (re-find (rp "\\p{sc=Latin}+") "abc1")
          (re-find (rp "\\p{script=Greek}+") "αβ1")
          (re-find (rp "\\P{IsLatin}") "abα")]))
  (is (thrown? java.util.regex.PatternSyntaxException (rp "\\p{IsNoSuchScript}"))))

(deftest c13-block-properties
  (is (= ["αβ" "abc" nil]
         [(re-find (rp "\\p{InGreek}+") "αβ1")
          (re-find (rp "\\p{blk=BasicLatin}+") "abcé")
          (re-find (rp "\\p{InBasicLatin}") "é")]))
  (is (thrown? java.util.regex.PatternSyntaxException (rp "\\p{InNoSuchBlock}"))))

(deftest c14-canon-eq-classes-and-properties
  (is (= [2 2 1 nil]
         (let [s (str "e" (char 769))]
           [(count (re-find (rp "(?c)[é]") s))
            (count (re-find (rp "(?c)\\p{L}") s))
            (count (re-find (rp "(?c).") s))
            (re-find (rp "(?c)é") s)]))))
