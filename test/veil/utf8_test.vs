(ns veil.utf8-test
  "Veil on the current runtime: offsets count UTF-8 bytes, so a step that
   must be one character wide — cursor left/right, backspace, delete, and
   the column a vertical move keeps — goes by character boundaries. ASCII
   text moves exactly as before (commands_test)." {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.text :as t]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.view :as v]
            [veil.commands :as cmd]
            [veil.input :as inp]))

(defn make-view [text] (v/create-view (st/create-state text)))
(defn view-text [view] (t/text->string (:doc (v/view-state view))))
(defn view-cursor-pos [view] (:from (sel/selection-main (:selection (v/view-state view)))))
(defn at [view pos] (v/view-dispatch view {:selection (sel/cursor pos)}))

;; "aé\n😀b" is 9 bytes: a 0 · é 1-2 · newline 3 · 😀 4-7 · b 8

(deftest char-boundaries
  (let [doc (t/text-from-string "aé\n😀b")]
    (is (= 9 (t/text-length doc)) "offsets count bytes")
    (is (= 1 (t/prev-char-pos doc 3)) "back over é")
    (is (= 3 (t/next-char-pos doc 1)) "forward over é")
    (is (= 3 (t/prev-char-pos doc 4)) "back over the line break")
    (is (= 4 (t/next-char-pos doc 3)) "forward over the line break")
    (is (= 4 (t/prev-char-pos doc 8)) "back over a 4-byte character")
    (is (= 8 (t/next-char-pos doc 4)) "forward over a 4-byte character")
    (is (= 0 (t/prev-char-pos doc 0)) "the start stays")
    (is (= 9 (t/next-char-pos doc 9)) "the end stays")))

(deftest columns-count-characters
  (is (= 2 (t/char-column "ééx" 4)) "byte 4 is column 2")
  (is (= 4 (t/column-offset "ééx" 2)) "column 2 is byte 4")
  (is (= 5 (t/column-offset "ééx" 7)) "past the end clamps to the length"))

(deftest cursor-moves-by-character
  (is (= 1 (view-cursor-pos (cmd/cursor-char-left (at (make-view "aé") 3)))) "left over é")
  (is (= 3 (view-cursor-pos (cmd/cursor-char-right (at (make-view "aé") 1)))) "right over é")
  (is (= "axé" (view-text (-> (make-view "aé") (at 3) (cmd/cursor-char-left) (cmd/insert-text "x"))))
      "typing after a step left keeps é whole"))

(deftest delete-by-character
  (is (= "a" (view-text (cmd/delete-char-backward (at (make-view "aé") 3)))) "backspace removes é whole")
  (is (= "a" (view-text (cmd/delete-char-forward (at (make-view "aé") 1)))) "delete removes é whole")
  (is (= "ab" (view-text (cmd/delete-char-backward (at (make-view "a😀b") 5))))
      "backspace removes a 4-byte character whole"))

;; "ééx\nabcd": line 1 is bytes 0-5 (é é x), line 2 starts at 6 (a 6 · b 7 · c 8 · d 9)

(deftest vertical-moves-keep-the-character-column
  (is (= 4 (view-cursor-pos (cmd/cursor-line-up (at (make-view "ééx\nabcd") 8))))
      "up from column 2 lands at column 2 (byte 4)")
  (is (= 8 (view-cursor-pos (cmd/cursor-line-down (at (make-view "ééx\nabcd") 4))))
      "down from column 2 lands at column 2")
  (is (= 2 (view-cursor-pos (cmd/cursor-line-up (at (make-view "ééx\nabcd") 7))))
      "up from column 1 lands between the two é, never inside one")
  (is (= 2 (view-cursor-pos (cmd/cursor-line-up (at (make-view "é\nabcd") 7))))
      "a shorter line clamps to its end"))

;; a click's column counts character cells (the default oracle's char-width is 8 px)

(deftest a-click-column-counts-characters
  (let [view (make-view "ééx")]
    (is (= 2 (inp/coords->pos 8 0 view)) "the second column starts at byte 2")
    (is (= 5 (inp/coords->pos 800 0 view)) "past the end clamps to the line's end")))
