(ns veil.highlight-test
  "Phase 19 gate tests for syntax highlighting tokenizer." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.app.highlight :as h]))

;; ═══════════════════════════════════════════════════════════════════
;; Language detection
;; ═══════════════════════════════════════════════════════════════════

(deftest detect-language-clojure
  (testing "Clojure file extensions detected"
    (is (= :clojure (h/detect-language "foo.vs")))
    (is (= :clojure (h/detect-language "bar.clj")))
    (is (= :clojure (h/detect-language "baz.cljs")))
    (is (= :clojure (h/detect-language "qux.cljc")))
    (is (= :clojure (h/detect-language "data.edn")))))

(deftest detect-language-javascript
  (testing "JavaScript file extensions detected"
    (is (= :javascript (h/detect-language "foo.js")))
    (is (= :javascript (h/detect-language "bar.ts")))
    (is (= :javascript (h/detect-language "baz.mjs")))
    (is (= :javascript (h/detect-language "qux.jsx")))))

(deftest detect-language-default
  (testing "Unknown extensions default to clojure"
    (is (= :clojure (h/detect-language "foo.txt")))
    (is (= :clojure (h/detect-language nil)))))

;; ═══════════════════════════════════════════════════════════════════
;; Clojure tokenizer — keywords
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-keyword
  (testing "Keyword token"
    (let [tokens (h/tokenize-clj ":foo")]
      (is (= 1 (count tokens)))
      (is (= :keyword (:type (first tokens))))
      (is (= ":foo" (:text (first tokens)))))))

(deftest tokenize-clj-namespaced-keyword
  (testing "Namespaced keyword"
    (let [tokens (h/tokenize-clj ":my.ns/key")]
      (is (= 1 (count tokens)))
      (is (= :keyword (:type (first tokens))))
      (is (= ":my.ns/key" (:text (first tokens)))))))

;; ═══════════════════════════════════════════════════════════════════
;; Clojure tokenizer — strings
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-string
  (testing "String literal"
    (let [tokens (h/tokenize-clj "\"hello\"")]
      (is (= 1 (count tokens)))
      (is (= :string (:type (first tokens))))
      (is (= "\"hello\"" (:text (first tokens)))))))

(deftest tokenize-clj-string-with-escape
  (testing "String with escape"
    (let [tokens (h/tokenize-clj "\"he\\\"llo\"")]
      (is (= 1 (count tokens)))
      (is (= :string (:type (first tokens)))))))

;; ═══════════════════════════════════════════════════════════════════
;; Clojure tokenizer — comments
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-comment
  (testing "Comment line"
    (let [tokens (h/tokenize-clj ";; this is a comment")]
      (is (= 1 (count tokens)))
      (is (= :comment (:type (first tokens))))
      (is (= ";; this is a comment" (:text (first tokens)))))))

(deftest tokenize-clj-inline-comment
  (testing "Inline comment after code"
    (let [tokens (h/tokenize-clj "(def x 1) ;; inline")]
      ;; Last token should be comment
      (is (= :comment (:type (last tokens)))))))

;; ═══════════════════════════════════════════════════════════════════
;; Clojure tokenizer — numbers
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-number
  (testing "Integer"
    (let [tokens (h/tokenize-clj "42")]
      (is (= 1 (count tokens)))
      (is (= :number (:type (first tokens))))
      (is (= "42" (:text (first tokens)))))))

(deftest tokenize-clj-float
  (testing "Float"
    (let [tokens (h/tokenize-clj "3.14")]
      (is (= 1 (count tokens)))
      (is (= :number (:type (first tokens))))
      (is (= "3.14" (:text (first tokens)))))))

;; ═══════════════════════════════════════════════════════════════════
;; Clojure tokenizer — special forms
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-special
  (testing "Special form"
    (let [tokens (h/tokenize-clj "defn")]
      (is (= 1 (count tokens)))
      (is (= :special (:type (first tokens))))
      (is (= "defn" (:text (first tokens)))))))

(deftest tokenize-clj-let-special
  (testing "let is a special form"
    (let [tokens (h/tokenize-clj "let")]
      (is (= :special (:type (first tokens)))))))

;; ═══════════════════════════════════════════════════════════════════
;; Clojure tokenizer — parens
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-parens
  (testing "Parens and brackets"
    (let [tokens (h/tokenize-clj "()[]{}")]
      (is (= 6 (count tokens)))
      (is (every? (fn [t] (= :paren (:type t))) tokens)))))

;; ═══════════════════════════════════════════════════════════════════
;; Clojure tokenizer — symbols
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-symbol
  (testing "Regular symbol"
    (let [tokens (h/tokenize-clj "foo-bar")]
      (is (= 1 (count tokens)))
      (is (= :symbol (:type (first tokens))))
      (is (= "foo-bar" (:text (first tokens)))))))

;; ═══════════════════════════════════════════════════════════════════
;; Clojure tokenizer — mixed content
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-mixed
  (testing "Mixed line with multiple token types"
    (let [tokens (h/tokenize-clj "(defn foo [x] (+ x 42 :bar \"baz\"))")
          types (into #{} (map (fn [t] (:type t)) tokens))]
      (is (contains? types :special))    ;; defn
      (is (contains? types :keyword))    ;; :bar
      (is (contains? types :string))     ;; "baz"
      (is (contains? types :number))     ;; 42
      (is (contains? types :paren)))))   ;; (, ), [, ]

(deftest tokenize-clj-empty
  (testing "Empty string returns empty tokens"
    (is (= [] (h/tokenize-clj "")))))

;; ═══════════════════════════════════════════════════════════════════
;; JavaScript tokenizer
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-js-keyword
  (testing "JS keywords"
    (let [tokens (h/tokenize-js "const")]
      (is (= 1 (count tokens)))
      (is (= :special (:type (first tokens)))))))

(deftest tokenize-js-string
  (testing "JS double-quoted string"
    (let [tokens (h/tokenize-js "\"hello\"")]
      (is (= 1 (count tokens)))
      (is (= :string (:type (first tokens)))))))

(deftest tokenize-js-single-string
  (testing "JS single-quoted string"
    (let [tokens (h/tokenize-js "'hello'")]
      (is (= 1 (count tokens)))
      (is (= :string (:type (first tokens)))))))

(deftest tokenize-js-comment
  (testing "JS line comment"
    (let [tokens (h/tokenize-js "// comment")]
      (is (= 1 (count tokens)))
      (is (= :comment (:type (first tokens)))))))

(deftest tokenize-js-number
  (testing "JS number"
    (let [tokens (h/tokenize-js "42")]
      (is (= 1 (count tokens)))
      (is (= :number (:type (first tokens)))))))

(deftest tokenize-js-mixed
  (testing "JS mixed line"
    (let [tokens (h/tokenize-js "const x = 42;")
          types (into #{} (map (fn [t] (:type t)) tokens))]
      (is (contains? types :special))    ;; const
      (is (contains? types :number))     ;; 42
      (is (contains? types :operator)))));; =

;; ═══════════════════════════════════════════════════════════════════
;; Roundtrip — text preserved
;; ═══════════════════════════════════════════════════════════════════

(deftest tokenize-clj-roundtrip
  (testing "All text is preserved in tokens"
    (let [line "(defn foo [x] (+ x 42 :bar \"baz\"))"
          tokens (h/tokenize-clj line)
          reconstructed (apply str (map (fn [t] (:text t)) tokens))]
      (is (= line reconstructed)))))

(deftest tokenize-js-roundtrip
  (testing "All JS text is preserved in tokens"
    (let [line "const x = 42; // comment"
          tokens (h/tokenize-js line)
          reconstructed (apply str (map (fn [t] (:text t)) tokens))]
      (is (= line reconstructed)))))
