(ns veil.peer-editor-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.view :as v]
            [veil.peer-editor :as pe]))

(deftest peer-editor
  ;; Create editor
  (let [ed (pe/create-editor "hello world" "/tmp/test.vs")]
    (is (= :peer-editor (:type ed)) "type")
    (is (= "hello world" (pe/editor-text ed)) "text")
    (is (= "/tmp/test.vs" (pe/editor-path ed)) "path")
    (is (not (pe/editor-dirty? ed)) "not dirty initially")
    ;; Dispatch a change
    (let [ed2 (pe/editor-dispatch ed {:from 5 :insert "!"})]
      (is (pe/editor-dirty? ed2) "dirty after edit")
      (is (= "hello! world" (pe/editor-text ed2)) "text after insert"))
    ;; Handle key event
    (let [ed3 (pe/editor-handle-key ed {:key "ArrowRight"})]
      (is (some? (:view ed3)) "key handled"))
    ;; Scroll
    (let [ed4 (pe/editor-scroll ed 100)]
      (is (= 100 (:scroll-top (:view ed4))) "scroll applied"))
    ;; Hiccup
    (let [hiccup (pe/editor-hiccup ed)]
      (is (= :div (first hiccup)) "hiccup starts with div")
      (is (some? (str hiccup)) "hiccup renders"))))
