(ns veil.final-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.mobile :as mob]
            [veil.collab :as col]
            [veil.changeset :as cs]))

(deftest mobile-and-collab
  ;; Mobile: touch → click
  (let [click (mob/touch->click {:x 100 :y 200 :target-rect {:left 10 :top 20}})]
    (is (= 90 (:x click)) "touch x offset")
    (is (= 180 (:y click)) "touch y offset"))
  ;; Mobile: ARIA
  (let [aria (mob/editor-aria nil)]
    (is (= "textbox" (:role aria)))
    (is (= "true" (:aria-multiline aria))))
  ;; Mobile: announcement
  (let [ann (mob/announce "Cursor moved")]
    (is (= :div (first ann))))
  ;; Mobile: keyboard detection
  (is (mob/virtual-keyboard-visible? 800 400) "keyboard visible")
  (is (not (mob/virtual-keyboard-visible? 800 750)) "keyboard hidden")
  ;; Collab: create state
  (let [cs-state (col/make-collab-state 1)]
    (is (= 1 (col/collab-version cs-state))))
  ;; Collab: send + confirm
  (let [cs1 (col/make-collab-state 1)
        change (cs/simple-change 5 5 5 "!")
        cs2 (col/send-changes cs1 change)]
    (is (= 1 (count (col/sendable-updates cs2))) "one unconfirmed")
    (let [cs3 (col/confirm-updates cs2 1)]
      (is (= 0 (count (col/sendable-updates cs3))) "confirmed")
      (is (= 2 (col/collab-version cs3)) "version bumped"))))
