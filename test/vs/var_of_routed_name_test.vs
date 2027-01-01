;; var_of_routed_name_test.vs — the var of a function that a program reads in chars (clojure.string's case, trim, search,
;; and clojure.core's count) calls what the name itself calls: by an alias, in full, referred, as a value (expected
;; values: Clojure 1.12.0's)
(ns var-of-routed-name-test
  (:refer-clojure :exclude [replace])
  (:require [clojure.string :as str :refer [lower-case replace]]
            [clojure.test :refer [deftest is]]))

(deftest case-over-chars
  (is (= "ÉA" (clojure.string/upper-case "éa")))
  (is (= "ÉA" (#'clojure.string/upper-case "éa")))
  (is (= "ÉA" (#'str/upper-case "éa")))
  (is (= "éa" (#'lower-case "ÉA")))
  (is (= "bababab" (replace "aaa" "" "b") (#'replace "aaa" "" "b") (#'str/replace "aaa" "" "b")))
  (is (= ["ÉA" "Ü"] (map #'str/upper-case ["éa" "ü"])))
  (is (= "ÉA" ((deref #'str/upper-case) "éa"))))

(deftest text-over-chars
  (is (= 1 (#'str/index-of "éa" "a")))
  (is (= "a" (#'str/trim (str (char 0x2003) "a"))))
  (is (= [true false] [(#'str/blank? (str (char 0x2003))) (#'str/blank? "é")]))
  (is (= [1 2] (map #'count ["é" "éa"])))
  (is (= "a" (#'subs "éa" 1))))

(deftest the-var-keeps-its-name
  (is (= "#'clojure.string/upper-case" (str #'str/upper-case)))
  (is (= #'clojure.string/upper-case #'str/upper-case)))
