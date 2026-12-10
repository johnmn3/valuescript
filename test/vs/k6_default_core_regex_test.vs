(ns k6-default-core-regex-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; K6 (docs/cohost-in-vs/K6-HANDOFF.md): on THE DEFAULT CORE, re-find, re-matches, re-seq, re-matcher and re-groups are
;; cohost.core's, over cohost.shim's java.util.regex.Matcher, which asks the host adapter (vendor/cohost/src/cohost/
;; hosts/vs.vs) for :re-find-at, :re-match-full and :re-group-count. MEASURED before: the VS adapter provided none of
;; them, so the first regex of a program on the default core threw "cohost: this host provides no :re-find-at" (gen3:
;; the front compiled by a front on the default core, RUN-TRIP form 6992).

(deftest re-find-and-re-seq
  (testing "a find, its groups, every match"
    (is (= "123" (re-find #"\d+" "ab123cd")))
    (is (= ["a1" "a"] (re-find #"(a)\d" "xa1")))
    (is (= ["a" "a" nil] (re-find #"(a)(x)?" "ab")))
    (is (nil? (re-find #"z" "ab")))
    (is (= ["1" "22" "333"] (re-seq #"\d+" "1a22b333")))
    (is (= ["" "bb" "" ""] (re-seq #"b*" "abba")))
    (is (= ["a"] (re-seq #"^a" "aaa")))
    (is (= ["éé" "é"] (re-seq #"é+" "xééyé")))))

(deftest re-matches-and-matchers
  (testing "a whole match"
    (is (= ["ab" "b"] (re-matches #"a(b)" "ab")))
    (is (= "ab" (re-matches #"ab" "ab")))
    (is (nil? (re-matches #"a" "ab"))))
  (testing "a matcher walks its subject"
    (let [m (re-matcher #"\d" "a1b2")]
      (is (= "1" (re-find m)))
      (is (= "2" (re-find m)))
      (is (nil? (re-find m)))))
  (testing "the string library's regex arms"
    (is (= ["a" "b" "c"] (str/split "a,b,c" #",")))
    (is (= "x-y-z" (str/replace "x y z" #" " "-")))))
