(ns data-trim-test
  "A program's data is the leaves it addresses (vs/docs/abi.md): a program linked over the core
   writes only the baked leaves its own bodies and the image's words address. Each deftest reads values the core's baked
   leaves carry — the printer's words, names, keywords and symbols, string methods, an exception's message and data — so a
   leaf the trim dropped while the program still addressed it would print wrong or trip."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest printer-leaves
  (testing "the printer's baked words"
    (is (= "nil" (pr-str nil)))
    (is (= "true" (pr-str true)))
    (is (= "false" (pr-str false)))
    (is (= "[1 :k \"s\"]" (pr-str [1 :k "s"])))
    (is (= "{:a 1}" (pr-str {:a 1})))
    (is (= "#{1}" (pr-str #{1})))
    (is (= "(1 2)" (pr-str '(1 2))))
    (is (= "[]" (pr-str [])))
    (is (= "{}" (pr-str {})))
    (is (= "\"a\\\"b\"" (pr-str "a\"b")))
    (is (= "(0 1 2)" (pr-str (range 3))))
    (is (= "(2 3)" (pr-str (map inc [1 2]))))))

(deftest names-keywords-symbols
  (testing "names read back from keywords and symbols"
    (is (= ":a" (pr-str :a)))
    (is (= ":a/b" (pr-str :a/b)))
    (is (= "sym" (pr-str 'sym)))
    (is (= "x/y" (pr-str 'x/y)))
    (is (= "kw" (name :ns/kw)))
    (is (= "ns" (namespace :ns/kw)))
    (is (= "q" (name 'p/q)))
    (is (= "p" (namespace 'p/q)))
    (is (= :abc (keyword "abc")))
    (is (= :n/k (keyword "n" "k")))
    (is (= 'x (symbol "x")))))

(deftest strings
  (testing "str, subs and the host string methods"
    (is (= "" (str nil)))
    (is (= ":a" (str :a)))
    (is (= "1x:y" (str 1 "x" :y)))
    (is (= "el" (subs "hello" 1 3)))
    (is (true? (.includes "abc host:x" "host:x")))
    (is (= 2 (.indexOf "hello" "l")))))

(deftest exception-leaves
  (testing "an exception's message and data"
    (is (= ["boom" {:k 1}] (try (throw (ex-info "boom" {:k 1})) (catch :default e [(ex-message e) (ex-data e)]))))))
