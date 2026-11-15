(ns split-regex-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; sim-fixes-2 (d2c): `clojure.string/split` on a REGEX — Java's Pattern.split, which Clojure's split is — over the
;; program runtime's Pike VM. Before (MEASURED on the work's B0 builder, 2026-10-03): `(str/split "a,b,,c" #",")`
;; trapped (rc 134: the regex reached the literal split's string check) and the 3-arity was a named trip
;; (`RUN-TRIP clojure.string/split`). Every expected value below is what Clojure answers (babashka on this box,
;; 2026-10-03); a string separator stays this runtime's literal split.

(deftest split-on-a-regex
  (is (= ["a" "b" "" "c"] (str/split "a,b,,c" #",")))
  (is (= ["a" "b" "c"] (str/split "a1b22c" #"\d+")))
  (is (= ["a" "b"] (str/split "a,b,," #",")))
  (is (= ["" "a"] (str/split ",a" #",")))
  (is (= ["abc"] (str/split "abc" #",")))
  (is (= [""] (str/split "" #",")))
  (is (= [] (str/split "," #",")))
  (is (= ["q" "w" "e"] (str/split "q  w e" #"\s+")))
  (is (= ["a" "b" "c"] (str/split "a.b.c" #"\.")))
  (is (= ["x" "y"] (str/split "x1y" #"(\d)")))
  (is (= ["" "lead"] (str/split "  lead" #"\s+")))
  (is (= ["héllo" "wörld"] (str/split "héllo wörld" #" ")))
  (is (vector? (str/split "a,b" #","))))

(deftest split-zero-width-matches
  (is (= ["a" "b" "c"] (str/split "abc" #"")))
  (is (= ["b"] (str/split "baa" #"a*"))))

(deftest split-with-a-limit
  (is (= ["a" "b c"] (str/split "a b c" #" " 2)))
  (is (= ["a b c"] (str/split "a b c" #" " 1)))
  (is (= ["a" "b" "" ""] (str/split "a,b,," #"," -1)))
  (is (= ["a" "b" ","] (str/split "a,b,," #"," 3)))
  (is (= ["a" "b"] (str/split "a,b" #"," 0)))
  (is (= ["a" "b,c,d"] (str/split "a,b,c,d" #"," 2)))
  (is (= ["a" "bc"] (str/split "abc" #"" 2))))

(deftest split-on-a-string-stays-literal
  (is (= ["a" "b" "" "c"] (str/split "a,b,,c" ",")))
  (is (= ["a.b"] (str/split "a.b" "|")))
  (is (= ["a" "b,c"] (str/split "a,b,c" "," 2)))
  (is (= ["a" "b" "" ""] (str/split "a,b,," "," -1))))

(deftest split-refusals-are-catchable
  (is (= :refused (try (str/split "a" 7) (catch :default e :refused))))
  (is (= :refused (try (str/split nil #",") (catch :default e :refused))))
  ;; an inline flag is served (UP1 C4 — refused before), Java's answer; so is \G (L10 C7, commit 92d9a3e8b5 — refused
  ;; before): Pattern.split walks one Matcher's find, and \G is the end of that matcher's previous match, so "a" splits
  ;; to nothing (the one empty segment before the a, then the trailing empty one — both dropped at limit 0) and "aab"
  ;; to ["" "" "b"] (Clojure on JDK 21; re-checked 2026-10-25 with babashka 1.13.226 over JDK 25's Pattern)
  (is (= [] (str/split "a" #"(?i)a")))
  (is (= [] (str/split "a" #"\Ga")))
  (is (= ["" "" "b"] (str/split "aab" #"\Ga"))))
