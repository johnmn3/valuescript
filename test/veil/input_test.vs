(ns veil.input-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.input :as inp]))

(deftest key-and-text-input
  ;; T-6-01: printable char → insert spec
  (let [state (st/create-state "hello")
        spec (inp/key-event->spec state {:key "a"})]
    (is (= "a" (:insert spec)) "printable char"))
  ;; T-6-02: Enter → newline
  (let [state (st/create-state "hello")
        spec (inp/key-event->spec state {:key "Enter"})]
    (is (= "\n" (:insert spec)) "Enter → newline"))
  ;; T-6-03: ctrl+key → nil (handled by keymap)
  (let [state (st/create-state "hello")
        spec (inp/key-event->spec state {:key "z" :ctrl true})]
    (is (nil? spec) "ctrl+key not a text input"))
  ;; T-6-04: text input replaces selection
  (let [state (assoc (st/create-state "hello world")
                :selection (sel/editor-selection [(sel/sel-range 6 11)]))
        spec (inp/text-input->spec state "earth")]
    (is (= 6 (:from spec)))
    (is (= 11 (:to spec)))
    (is (= "earth" (:insert spec))))
  ;; T-6-05: Tab → 2 spaces
  (let [state (st/create-state "")
        spec (inp/key-event->spec state {:key "Tab"})]
    (is (= "  " (:insert spec)))))

(deftest composition-and-mouse
  ;; T-6-06: composition lifecycle
  (let [state (st/create-state "hello")
        comp (inp/composition-start state)
        comp2 (inp/composition-update comp "ni")
        spec (inp/composition-end comp2 "nihao")]
    (is (:composing comp) "composing flag")
    (is (= "ni" (:text comp2)) "preview text")
    (is (= "nihao" (:insert spec)) "final text"))
  ;; T-6-07: click → cursor
  (let [sel-result (inp/click->selection 5)]
    (is (= 5 (:from (sel/selection-main sel-result)))))
  ;; T-6-08: shift-click → range
  (let [sel-result (inp/click->selection 10 true 5)]
    (is (= 5 (:from (sel/selection-main sel-result))))
    (is (= 10 (:to (sel/selection-main sel-result)))))
  ;; T-6-09: drag lifecycle
  (let [drag (inp/drag-start 5)
        drag2 (inp/drag-move drag 15)
        sel-result (inp/drag-end drag2)]
    (is (:dragging drag) "dragging flag")
    (is (= 15 (:head drag2)))
    (is (= 5 (:from (sel/selection-main sel-result))))
    (is (= 15 (:to (sel/selection-main sel-result)))))
  ;; T-6-10: cut with selection
  (let [state (assoc (st/create-state "hello world")
                :selection (sel/editor-selection [(sel/sel-range 6 11)]))
        result (inp/cut->spec state)]
    (is (some? result) "cut produces spec")
    (is (= "world" (:text result))))
  ;; T-6-11: cut without selection → nil
  (let [state (st/create-state "hello")
        result (inp/cut->spec state)]
    (is (nil? result) "no selection → no cut"))
  ;; T-6-12: paste
  (let [state (st/create-state "hello")
        spec (inp/paste->spec state " world")]
    (is (= " world" (:insert spec)))))
