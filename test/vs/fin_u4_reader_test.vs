(ns fin-u4-reader-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as fu4s]))

;; UP1 finish, unit 4 — the reader: run-time reads (read-string, read) as Clojure's LispReader reads them against *ns*
;; (core.vs "UP1 FINISH, unit 4"; reader.vs rc-mode, vs-read-tagged, vs-number-whole, vs-read-keyword), reader
;; conditionals in a compiled source, auto-resolved keywords in a compiled source (analyzer.vs resolve-auto-kw), and the
;; reader's strictness. Every expectation is JVM Clojure 1.12.0's, read on the work's box. Before (MEASURED on the UP1
;; final collation's builder, 570ba338): read-string left `x as (clojure.core/syntax-quote x), read #? as a call of an
;; unresolvable reader-conditional, could not read #user.R{…}, read ::k unqualified, kept duplicate literal keys, read
;; 1_000 as 1 and _000.

(defrecord Fu4R [a b])

(deftest fu4-syntax-quote
  (is (= '(quote user/x) (binding [*ns* (the-ns 'user)] (read-string "`x"))))
  (is (= 'x (read-string "`~x")))
  (is (= '(quote clojure.core/map) (read-string "`map")))
  (is (= '(quote clojure.core/when) (read-string "`when")))
  (is (= '(quote clojure.core/defmacro) (read-string "`defmacro")))
  (is (= '(quote &) (read-string "`&")))
  (is (= '(quote fn*) (read-string "`fn*")))
  (is (= '(quote java.lang.String) (read-string "`String")))
  (is (= '(quote .foo) (read-string "`.foo")))
  (is (= '(quote a.b.C) (read-string "`a.b.C")))
  (is (= '(quote nil) (read-string "`nil")))
  (is (= :a (read-string "`:a")))
  (is (= "s" (read-string "`\"s\"")))
  (is (= '(clojure.core/list) (read-string "`()")))
  (is (= '(clojure.core/seq (clojure.core/concat (clojure.core/list (quote fin-u4-reader-test/a)) b))
         (binding [*ns* (the-ns 'fin-u4-reader-test)] (read-string "`(a ~@b)"))))
  (is (= '(clojure.core/apply clojure.core/hash-set (clojure.core/seq (clojure.core/concat (clojure.core/list 1))))
         (read-string "`#{1}")))
  (is (= '(clojure.core/apply clojure.core/vector (clojure.core/seq (clojure.core/concat (clojure.core/list 1) (clojure.core/list b))))
         (read-string "`[1 ~b]")))
  (testing "a foo# is one gensym across the template"
    (let [f (read-string "`(a# a#)")]
      (is (= (second (second (second f))) (second (nth (second f) 2))))))
  (testing "a nested template expands inner first"
    (is (= '(clojure.core/seq (clojure.core/concat (clojure.core/list (quote quote)) (clojure.core/list (quote clojure.core/map))))
           (read-string "``map"))))
  (is (thrown-with-msg? IllegalStateException #"splice not in list" (read-string "`~@a"))))

(deftest fu4-reader-conditionals
  (is (= 1 #?(:clj 1 :cljs 2 :default 3)))
  (is (= 2 #?(:no-such-dialect 1 :default 2)))
  (is (= [1 2 3] [#?@(:clj [1 2 3] :cljs [4 5])]))
  (is (= [] [#?@(:jolt [1 2 3] :cljs [4 5])]))
  (is (thrown-with-msg? RuntimeException #"Conditional read not allowed" (read-string "#?(:clj 1)")))
  (is (= 1 (read-string {:read-cond :allow} "#?(:clj 1 :cljs 2)")))
  (is (= 1 (read-string {:read-cond :allow :features #{:cljs}} "#?(:cljs 1 :clj 2)")))
  (is (= [2] (read-string {:read-cond :allow} "[#?(:cljs 1) 2]")))
  (is (= [1 2 3] (read-string {:read-cond :allow} "[#?@(:clj [1 2]) 3]")))
  (let [rc (read-string {:read-cond :preserve} "#?(:clj 1 :cljs 2)")]
    (is (reader-conditional? rc))
    (is (= '(:clj 1 :cljs 2) (:form rc)))
    (is (= false (:splicing? rc)))
    (is (= "#?(:clj 1 :cljs 2)" (pr-str rc))))
  (is (= "#?@(:clj [1])" (pr-str (reader-conditional '(:clj [1]) true))))
  (is (= (reader-conditional '(:clj 1) false) (reader-conditional '(:clj 1) false)))
  (is (not (reader-conditional? 1)))
  (is (tagged-literal? (tagged-literal 'inst "2020")))
  (is (not (tagged-literal? 1)))
  (is (= "#foo 1" (pr-str (tagged-literal 'foo 1)))))

(deftest fu4-tags-and-records
  (is (= 1 (:a (read-string "#fin_u4_reader_test.Fu4R{:a 1}"))))
  (is (= nil (:b (read-string "#fin_u4_reader_test.Fu4R{:a 1}"))))
  (is (= 2 (:b (read-string "#fin_u4_reader_test.Fu4R[1 2]"))))
  (is (thrown-with-msg? RuntimeException #"Unexpected number of constructor arguments" (read-string "#fin_u4_reader_test.Fu4R[1]")))
  (is (thrown? ClassNotFoundException (read-string "#nope.Nope{:a 1}")))
  (is (= '(+ 1 2) (:a #fin_u4_reader_test.Fu4R{:a (+ 1 2)})))
  (is (= ['foo 42] (binding [*default-data-reader-fn* (fn [tag v] [tag v])] (read-string "#foo 42"))))
  (is (= 42 (binding [*data-readers* {'foo (fn [v] (* 2 v))}] (read-string "#foo 21"))))
  (is (thrown-with-msg? RuntimeException #"No reader function for tag foo" (read-string "#foo 42")))
  (is (uuid? (read-string "#uuid \"00000000-0000-0000-0000-000000000000\""))))

(deftest fu4-auto-keywords
  (is (= "fin-u4-reader-test" (namespace ::k)))
  (is (= "clojure.string" (namespace ::fu4s/k)))
  (is (= :fin-u4-reader-test/k (case :fin-u4-reader-test/k ::k :fin-u4-reader-test/k :other)))
  (is (= :fin-u4-reader-test/k (binding [*ns* (the-ns 'fin-u4-reader-test)] (read-string "::k"))))
  (is (thrown-with-msg? RuntimeException #"Invalid token" (read-string "::nope-alias/k")))
  (derive ::fu4-child ::fu4-parent)
  (is (isa? ::fu4-child ::fu4-parent)))

(deftest fu4-strictness
  (is (thrown-with-msg? IllegalArgumentException #"Duplicate key: :a" (read-string "{:a 1 :a 2}")))
  (is (thrown-with-msg? IllegalArgumentException #"Duplicate key: 1" (read-string "#{1 1}")))
  (is (thrown-with-msg? NumberFormatException #"Invalid number: 1a" (read-string "1a")))
  (is (thrown-with-msg? NumberFormatException #"Invalid number: 1_000" (read-string "1_000")))
  (is (= 1.0 (read-string "1.")))
  (is (= 34 (read-string "042")))
  (is (thrown-with-msg? RuntimeException #"Unmatched delimiter: \)" (read-string "(def m {:a 1)")))
  (is (thrown-with-msg? RuntimeException #"Unmatched delimiter: \}" (read-string "[1 2}")))
  (is (thrown-with-msg? RuntimeException #"EOF while reading" (read-string "")))
  (is (thrown-with-msg? IllegalStateException #"arg literal must be %, %& or %integer" (read-string "#(%a)")))
  (is (thrown-with-msg? IllegalStateException #"arg literal must be %, %& or %integer" (read-string "#(%01)")))
  (is (some? (read-string "#(+ % %2 %&)"))))

;; a hex token's N suffix reads a BigInt (LispReader's intPat), a radix token's N is one of its digits; #uuid's default
;; data reader is (UUID/fromString s), an invalid string IllegalArgumentException (c5728 c5729 c5412)
(deftest fu4-hex-bigint-and-uuid-tags
  (is (= ["255N" "255N" "-255N"] (mapv (comp pr-str read-string) ["0xFFN" "0xffN" "-0xFFN"])))
  (is (= "255N" (pr-str (clojure.edn/read-string "0xFFN"))))
  (is (= 255 (read-string "0xFF")))
  (is (thrown? NumberFormatException (read-string "2r1010N")))
  (is (thrown? IllegalArgumentException (clojure.edn/read-string "#uuid \"not-a-uuid\"")))
  (is (thrown? IllegalArgumentException (read-string "#uuid \"not-a-uuid\"")))
  (is (= "550e8400-e29b-41d4-a716-446655440000"
         (str (clojure.edn/read-string "#uuid \"550e8400-e29b-41d4-a716-446655440000\"")))))
