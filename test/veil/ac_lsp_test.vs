(ns veil.ac-lsp-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.text :as t]
            [veil.autocomplete :as ac]
            [veil.lsp :as lsp]))

(deftest autocomplete-and-lsp
  ;; Autocomplete
  (let [c1 (ac/make-completion "defn" "Define function" "defn" :keyword)
        c2 (ac/make-completion "def" "Define var" "def" :keyword)
        c3 (ac/make-completion "let" "Local binding" "let" :keyword)
        state (ac/activate (ac/make-autocomplete-state) 0 [c1 c2 c3] "de")]
    (is (:active state) "active after activate")
    (is (= 2 (count (:filtered state))) "filtered to 'de' prefix")
    ;; Select next
    (let [s2 (ac/select-next state)]
      (is (= 1 (:selected s2)) "next selects second"))
    ;; Accept
    (let [result (ac/accept state)]
      (is (some? result) "accept produces spec")
      (is (= "defn" (:insert (:spec result)))))
    ;; Dismiss
    (let [s3 (ac/dismiss state)]
      (is (not (:active s3)))))
  ;; Word before cursor
  (let [doc (t/text-from-string "hello wor")
        w (ac/word-before-cursor doc 9)]
    (is (= "wor" (:text w)) "word-before-cursor"))
  ;; LSP messages
  (let [init (lsp/initialize-request "file:///tmp" {})
        open (lsp/did-open "file:///tmp/test.vs" "clojure" 1 "(ns test)")
        comp (lsp/completion-request 2 "file:///tmp/test.vs" 0 4)]
    (is (= "initialize" (:method init)))
    (is (= "textDocument/didOpen" (:method open)))
    (is (= "textDocument/completion" (:method comp))))
  ;; Parse completions
  (let [items [{:label "defn" :kind 3 :detail "fn"}
               {:label "def" :kind 6}]
        parsed (lsp/parse-completions items)]
    (is (= 2 (count parsed)))
    (is (= "defn" (:label (nth parsed 0))))
    (is (= :function (:comp-type (nth parsed 0))))))
