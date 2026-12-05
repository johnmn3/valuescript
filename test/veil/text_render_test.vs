(ns veil.text-render-test
  "veil.text-render: an editor view drawn as a terminal frame — a line's cells (tabs, control bytes, wide and
   combining characters, a byte that starts no character), clipping at both edges, the gutter and the status line,
   the cursor's cell, scrolling that follows the cursor, the selection, and the bytes of a paint and a repaint."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [veil.text :as t]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.view :as v]
            [veil.commands :as cmd]
            [veil.text-render :as tr]
            [vs.term.lineedit :as le]))

(defn tview [text rows] (tr/terminal-view (v/create-view (st/create-state text)) (dec rows)))
(defn at [view pos] (v/view-dispatch view {:selection (sel/cursor pos)}))
(defn line-from [view n] (:from (t/text-line (:doc (v/view-state view)) n)))

(defn numbered
  "\"line 1\\nline 2\\n...\" up to n"
  [n]
  (loop [i 1 out []]
    (if (> i n)
      (apply vs.core/bytes out)
      (recur (inc i) (conj out (if (= i 1) "" "\n") "line " (str i))))))

(defn every-row-width
  "the cells of each row of frame f"
  [f]
  (loop [r 0 out []]
    (if (>= r (count (:rows f)))
      out
      (recur (inc r) (conj out (le/display-width (tr/row-text f r)))))))

;; ── cells ──────────────────────────────────────────────────────────

(deftest a-line-as-cells
  (is (= [[0 0 "a" 1] [1 1 "b" 1]] (tr/line-cells "ab" 4)))
  (is (= [[0 0 "a" 1] [1 1 "   " 3] [2 4 "b" 1]] (tr/line-cells "a\tb" 4)) "a tab runs to the next stop")
  (is (= [[0 0 "    " 4] [1 4 "    " 4]] (tr/line-cells "\t\t" 4)))
  (is (= [[0 0 "^A" 2] [1 2 "^?" 2]] (tr/line-cells (vs.core/bytes (vs.core/byte 1) (vs.core/byte 127)) 4)) "control bytes as ^X")
  (is (= [[0 0 "é" 1] [2 1 "x" 1]] (tr/line-cells "éx" 4)) "offsets count bytes, columns count cells")
  (is (= [[0 0 "😀" 2] [4 2 "a" 1]] (tr/line-cells "😀a" 4)) "a wide character takes two cells")
  (is (= [[0 0 "e" 1] [1 1 (vs.core/bytes (vs.core/byte 0xCC) (vs.core/byte 0x81)) 0] [3 1 "x" 1]]
         (tr/line-cells (vs.core/bytes "e" (vs.core/byte 0xCC) (vs.core/byte 0x81) "x") 4))
      "a combining mark takes none")
  (is (= [[0 0 tr/replacement-char 1] [1 1 "a" 1]] (tr/line-cells (vs.core/bytes (vs.core/byte 0xFF) "a") 4))
      "a byte that starts no character is U+FFFD, one byte")
  (is (= [] (tr/line-cells "" 4))))

(deftest offsets-to-columns
  ;; a 0 · tab 1 (cells 1-3) · b 2 (cell 4) · é 3-4 (cell 5) · 😀 5-8 (cells 6-7) · c 9 (cell 8)
  (let [cells (tr/line-cells "a\tbé😀c" 4)]
    (is (= 0 (tr/offset->col cells 0)))
    (is (= 1 (tr/offset->col cells 1)))
    (is (= 4 (tr/offset->col cells 2)))
    (is (= 5 (tr/offset->col cells 3)))
    (is (= 6 (tr/offset->col cells 5)))
    (is (= 8 (tr/offset->col cells 9)))
    (is (= 9 (tr/offset->col cells 10)) "the line's end")
    (is (= 9 (tr/cells-width cells)))))

(deftest clipping
  (let [cells (tr/line-cells "ab😀cd" 4)]
    (is (= "ab😀cd" (tr/clip cells 0 6)))
    (is (= "ab😀cd    " (tr/clip cells 0 10)) "padded past the end")
    (is (= " cd" (tr/clip cells 3 6)) "a wide character cut by the left edge is a space")
    (is (= "ab " (tr/clip cells 0 3)) "and by the right edge")
    (is (= "" (tr/clip cells 2 2))))
  (let [cells (tr/line-cells (vs.core/bytes "e" (vs.core/byte 0xCC) (vs.core/byte 0x81) "x") 4)]
    (is (= (vs.core/bytes "e" (vs.core/byte 0xCC) (vs.core/byte 0x81) "x") (tr/clip cells 0 2)) "a combining mark goes with its character")
    (is (= "x" (tr/clip cells 1 2)) "and is dropped with it"))
  (is (= "ab" (tr/fit "abc" 2)))
  (is (= "ab  " (tr/fit "ab" 4))))

(def tricky-lines
  "lines whose cells are not their bytes: tabs at every phase, control bytes, a wide character at each edge, combining
   marks, a C1 control, a byte that starts no character, one cut short"
  ["" "plain ascii" "a\tb\t\tc" "\tx" (vs.core/bytes "a" (vs.core/byte 1) "b" (vs.core/byte 127)) "ab😀cd" "😀" "宽字符 x 字"
   (vs.core/bytes "e" (vs.core/byte 0xCC) (vs.core/byte 0x81) "x" (vs.core/byte 0xCC) (vs.core/byte 0x81)) (vs.core/bytes (vs.core/byte 0xCC) (vs.core/byte 0x81) "lead")
   (vs.core/bytes "c1 " (vs.core/byte 0xC2) (vs.core/byte 0x85) " x") (vs.core/bytes (vs.core/byte 0xFF) "a" (vs.core/byte 0xC3)) "é\t😀\tz"])

(defn streamed-mismatches
  "every answer of text-col, text-width and text-clip for text at tab width tw that differs from its cells
   counterpart, as [what args streamed cells]"
  [text tw]
  (let [cells (tr/line-cells text tw)
        w (tr/cells-width cells)
        n (.-length text)
        out (if (= w (tr/text-width text tw)) [] [[:width tw (tr/text-width text tw) w]])
        out (loop [off 0 out out]
              (if (> off (inc n))
                out
                (let [s (tr/text-col text tw off) c (tr/offset->col cells off)]
                  (recur (inc off) (if (= s c) out (conj out [:col [tw off] s c]))))))]
    (loop [a 0 out out]
      (if (> a (+ w 1))
        out
        (recur (inc a)
               (loop [b a out out]
                 (if (> b (+ w 2))
                   out
                   (let [s (tr/text-clip text tw a b) c (tr/clip cells a b)]
                     (recur (inc b) (if (= s c) out (conj out [:clip [tw a b] s c])))))))))))

(deftest the-streamed-cells-are-the-cells
  ;; frame, follow and the status line walk a line's bytes instead of building its cells (a vector per character,
  ;; which a compiled program never frees); the walk answers exactly what the cells answer
  (loop [i 0]
    (when (< i (count tricky-lines))
      (let [text (nth tricky-lines i)]
        (is (= [] (streamed-mismatches text 4)) (vs.core/bytes "tab width 4: " text))
        (is (= [] (streamed-mismatches text 1)) (vs.core/bytes "tab width 1: " text))
        (is (= [] (streamed-mismatches text 3)) (vs.core/bytes "tab width 3: " text)))
      (recur (inc i)))))

;; ── the frame ──────────────────────────────────────────────────────

(deftest a-frame
  (let [f (tr/frame (tview "hello\nworld" 4) 4 20 {:title "a.txt"})]
    (is (= [4 20] (:size f)))
    (is (= "  1 hello           " (tr/row-text f 0)) "the gutter, then the line")
    (is (= "  2 world           " (tr/row-text f 1)))
    (is (= "                    " (tr/row-text f 2)) "past the end: blank")
    (is (= " a.txt  Ln 1, Col 1 " (tr/row-text f 3)) "the status line")
    (is (= [[:status " a.txt  Ln 1, Col 1 "]] (nth (:rows f) 3)))
    (is (= [:gutter "  1 "] (first (nth (:rows f) 0))))
    (is (= [0 4] (:cursor f)) "the cursor after the gutter")
    (is (= [20 20 20 20] (every-row-width f)) "every row is exactly the screen's width")))

(deftest the-message-and-a-narrow-status-line
  (let [f (tr/frame (tview "x" 3) 3 40 {:title "f.clj" :message "saved 1 B"})]
    (is (= " f.clj  saved 1 B           Ln 1, Col 1 " (tr/row-text f 2))))
  (is (= " loLn 1, Col 1 " (tr/status-line " long-file-name.txt" "Ln 1, Col 1 " 15)) "the left side is cut")
  (is (= "Ln 1, " (tr/status-line " f" "Ln 1, Col 1 " 6)) "the right side, cut, when nothing else fits"))

(deftest no-gutter
  (is (= "hi  " (tr/row-text (tr/frame (tview "hi" 3) 3 4 {}) 0)) "a screen too narrow for one")
  (is (= "hi        " (tr/row-text (tr/frame (tview "hi" 3) 3 10 {:gutter false}) 0)) "or turned off"))

(deftest the-cursor-cell
  ;; line 2 starts at 2: a 2 · é 3-4 · 😀 5-8 · b 9
  (let [f (tr/frame (at (tview "x\naé😀b" 4) 9) 4 24 {:title "u"})]
    (is (= [1 8] (:cursor f)) "a (1) é (1) 😀 (2) put b at cell 4, after the 4-cell gutter")
    (is (str/includes? (tr/row-text f 3) "Ln 2, Col 4") "the status line counts characters")))

(deftest tabs-and-control-bytes-on-screen
  (let [f (tr/frame (at (tview (vs.core/bytes "a\tb" (vs.core/byte 7)) 3) 3) 3 16 {:tab-width 4})]
    (is (= "  1 a   b^G     " (tr/row-text f 0)))
    (is (= [0 9] (:cursor f)) "the cursor before ^G: after a, the tab's three cells and b")))

(deftest a-keyword-led-line-is-text
  ;; the runtime carries a :-led string as a keyword; a line that starts with : is drawn as its bytes
  (let [f (tr/frame (tview "x\n:b 2" 3) 3 12 {})]
    (is (= "  2 :b 2    " (tr/row-text f 1)))))

;; ── scrolling ──────────────────────────────────────────────────────

(deftest scrolling-follows-the-cursor
  (let [view (tview (numbered 50) 6)
        down (tr/follow (at view (line-from view 40)) 6 30 {})
        f (tr/frame down 6 30 {})]
    (is (= 36 (tr/top-line down)) "line 40 is the last of 5 text rows: 36 to 40")
    (is (= " 36 line 36" (subs (tr/row-text f 0) 0 11)))
    (is (= " 40 line 40" (subs (tr/row-text f 4) 0 11)))
    (is (= [4 4] (:cursor f)))
    (is (= 36 (tr/top-line (tr/follow down 6 30 {}))) "a cursor on screen scrolls nothing")
    (let [up (tr/follow (at down (line-from down 10)) 6 30 {})]
      (is (= 10 (tr/top-line up)) "a line above the screen becomes its first")
      (is (= [0 4] (:cursor (tr/frame up 6 30 {})))))))

(deftest horizontal-scrolling
  (let [view (tr/follow (at (tview "0123456789abcdefghij" 3) 18) 3 14 {})
        f (tr/frame view 3 14 {})]
    (is (= 9 (:scroll-left view)) "10 text cells; the cursor at cell 18 is on the last of them")
    (is (= "  1 9abcdefghi" (tr/row-text f 0)))
    (is (= [0 13] (:cursor f)))
    (let [back (tr/follow (at view 2) 3 14 {})]
      (is (= 2 (:scroll-left back)) "moving left of the screen scrolls back to the cursor")
      (is (= "  1 23456789ab" (tr/row-text (tr/frame back 3 14 {}) 0))))))

;; ── the selection ──────────────────────────────────────────────────

(deftest the-selection
  ;; 1..8 covers \"ello\", the line break (one cell) and \"wo\"
  (let [view (v/view-dispatch (tview "hello\nworld" 4) {:selection (sel/editor-selection [(sel/sel-range 1 8)])})
        f (tr/frame view 4 20 {})]
    (is (= [[:gutter "  1 "] [nil "h"] [:selection "ello "] [nil "          "]] (nth (:rows f) 0)))
    (is (= [[:gutter "  2 "] [:selection "wo"] [nil "rld           "]] (nth (:rows f) 1)))
    (is (= [1 6] (:cursor f)) "the cursor is the selection's head")))

;; ── bytes ──────────────────────────────────────────────────────────

(deftest painting
  (let [f (tr/frame (tview "ab" 3) 3 12 {})
        p (tr/paint f)]
    (is (str/includes? p (vs.core/bytes tr/esc "[2J")) "a paint clears the screen")
    (is (str/includes? p (vs.core/bytes tr/esc "[1;1H" tr/esc "[2m  1 " tr/esc "[22mab")) "and draws each row")
    (is (str/includes? p (vs.core/bytes tr/esc "[3;1H" tr/esc "[7m")) "the status line inverted")
    (is (str/ends-with? p (vs.core/bytes tr/esc "[1;5H" tr/esc "[?25h")) "the cursor placed and shown last")
    (is (= "" (tr/repaint f f)) "an unchanged frame writes nothing")
    (is (= p (tr/repaint nil f)) "no frame on the screen: a whole paint")))

(deftest repainting-only-what-changed
  (let [view (tview "ab\ncd" 4)
        f1 (tr/frame view 4 16 {})
        f2 (tr/frame (cmd/insert-text view "X") 4 16 {})
        p (tr/repaint f1 f2)]
    (is (str/includes? p (vs.core/bytes tr/esc "[1;1H")) "the edited row")
    (is (str/includes? p (vs.core/bytes tr/esc "[4;1H")) "the status line (its column moved)")
    (is (not (str/includes? p (vs.core/bytes tr/esc "[2;1H"))) "not the row that did not change")
    (is (not (str/includes? p (vs.core/bytes tr/esc "[2J"))) "no clear")
    (is (str/ends-with? p (vs.core/bytes tr/esc "[1;6H" tr/esc "[?25h")))
    (is (str/includes? (tr/repaint f1 (tr/frame view 5 16 {})) (vs.core/bytes tr/esc "[2J")) "a new size paints it all")))

;; ── a frame over the frame on the screen ───────────────────────────

(defn kept-rows
  "how many of frame f's rows are rows of frame g — the same value, not an equal one"
  [f g]
  (loop [i 0 n 0]
    (if (>= i (count (:rows f)))
      n
      (recur (inc i)
             (if (loop [j 0]
                   (cond (>= j (count (:rows g))) false
                         (identical? (nth (:rows f) i) (nth (:rows g) j)) true
                         :else (recur (inc j))))
               (inc n)
               n)))))

(defn over-prev?
  "is view's frame drawn over the frame prev the frame drawn from nothing?"
  [view rows cols prev]
  (= (tr/frame view rows cols {:prev prev}) (tr/frame view rows cols {})))

(deftest a-frame-keeps-the-rows-it-draws-the-same
  ;; render! hands frame the frame on the screen: a row that would be drawn the same is that row, so a key builds
  ;; only what changed (a compiled program never frees what a frame builds) and repaint compares rows by identity
  (let [view (tr/follow (tview (numbered 60) 8) 8 30 {})
        f0 (tr/frame view 8 30 {})]
    (let [moved (tr/follow (at view (line-from view 3)) 8 30 {})]
      (is (over-prev? moved 8 30 f0))
      (is (= 7 (kept-rows (tr/frame moved 8 30 {:prev f0}) f0)) "the cursor moved: every text row kept"))
    (let [down (tr/follow (at view (line-from view 8)) 8 30 {})]
      (is (= 2 (tr/top-line down)))
      (is (over-prev? down 8 30 f0))
      (is (= 6 (kept-rows (tr/frame down 8 30 {:prev f0}) f0)) "one line scrolled: six rows kept, one drawn"))
    (let [typed (cmd/insert-text (at view (line-from view 2)) "X")]
      (is (over-prev? typed 8 30 f0))
      (is (= 6 (kept-rows (tr/frame typed 8 30 {:prev f0}) f0)) "text typed on line 2: the other six kept"))
    (is (over-prev? (cmd/insert-newline (at view (line-from view 2))) 8 30 f0) "a line break moves the rows below")
    (is (over-prev? (v/view-dispatch view {:selection (sel/editor-selection [(sel/sel-range 1 9)])}) 8 30 f0)
        "a selection")
    (is (over-prev? (assoc view :scroll-left 2) 8 30 f0) "a horizontal scroll")
    (is (= (tr/frame view 6 30 {:prev f0}) (tr/frame view 6 30 {})) "fewer rows")
    (is (identical? view (tr/follow view 8 30 {})) "a view already on its cursor is kept, not copied")))

;; ── the cursor read across namespaces ──────────────────────────────

(defn read-cursor
  "the cursor through a local argument: a fn named `cursor-pos` (an emitter intrinsic in every namespace) answered
   an address here"
  [view]
  (tr/cursor-offset view))

(deftest the-cursor-read-through-a-local
  (is (= 3 (read-cursor (at (tview "abcdef" 3) 3))))
  (is (= 3 (tr/cursor-offset (at (tview "abcdef" 3) 3)))))
