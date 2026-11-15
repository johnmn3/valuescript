(ns veil.keyword-text-test
  "A document whose text starts with `:`. The runtime carries a :-led string as a keyword — (string? \":a\") is
   false (vs/term/SCOPE-DECISIONS.md, defects found on the way) — so a state made from such text must not take it
   for a veil.text document: create-state and create-configured-state tell a document by its shape, not by
   string?. `vs edit` on an EDN file (its first byte `:`) opens through exactly this path." {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.text :as t]
            [veil.state :as st]
            [veil.facet :as fac]
            [veil.peer-editor :as pe]))

(deftest a-keyword-led-string-is-text
  (let [s (st/create-state ":a 1\n:b 2")]
    (is (= 2 (t/text-lines (:doc s))))
    (is (= ":a 1\n:b 2" (t/text->string (:doc s))))))

(deftest a-document-is-kept-as-it-is
  (let [doc (t/text-from-string "x")]
    (is (identical? doc (:doc (st/create-state doc))))
    (is (identical? doc (:doc (fac/create-configured-state doc []))))))

(deftest a-configured-state-too
  (is (= ":k" (t/text->string (:doc (fac/create-configured-state ":k" []))))))

(deftest the-vs-edit-path
  (let [ed (pe/create-editor ":kw\nline" "f.edn")]
    (is (= ":kw\nline" (pe/editor-text ed)))
    (is (= ":kw\nlineX" (pe/editor-text (pe/editor-dispatch ed {:from 9 :to 9 :insert "X"}))))))
