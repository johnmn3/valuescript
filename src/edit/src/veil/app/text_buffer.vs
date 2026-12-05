(ns veil.app.text-buffer
  "veil.app.text-buffer — pure cursor / selection / doc transitions for the
   veil editor: string math over the document text, no DOM, no host call.

   Seventeen members, camelCase so JS consumers read them by the same names:
   lineOffsets · docOffsetFromLineCol · lineColFromDocOffset ·

   isWordChar · wordBoundaryLeft · wordBoundaryRight · wordAt · lineAt ·
   moveCursorVertical · insertText · deleteBackward · deleteForward ·
   deleteWordBackward · deleteWordForward · moveCursor · selectAll ·
   selectionText. Every body is pure computation.

   Shapes: a doc is a host string, offsets are 0-based BYTE
   offsets (`.-length`, `.slice`, `.charCodeAt`), line / col results are 1-based `{line col}` plain objects, spans are
   `{from to}`, and an edit is `{doc cursor anchor}` with anchor `null` when the
   selection collapses. moveCursor returns `null` on no movement (its callers
   test that). A missing / nil anchor means a collapsed selection.

   Consumers: the browser boot (boot_entry.vs installs the compiled module
   into the page runtime after V.init + createRuntime; veil.app.boot requires
   it as `tb`) and test/veil_text_buffer_test.js (boots the runtime itself).

   The host Math calls answer whole offsets as longs (`long`), as the indices they are.")

;; ── line geometry ────────────────────────────────────────────────

(defn lineOffsets
  "[offset of line 1, offset of line 2, ...] — 0-based char offsets, as a host array."
  [doc]
  (let [out (js/Array.of 0)
        n   (.-length doc)]
    (do (loop [i 0]
          (if (< i n)
            (do (when (js/Object.is (.charCodeAt doc i) 10) (.push out (+ i 1)))
                (recur (+ i 1)))
            nil))
        out)))

(defn- -line-end
  "Offset of the end of 1-based `line` (before its newline); doc.length on the last line."
  [doc offs line]
  (if (< line (.-length offs)) (- (vs.core/aget offs line) 1) (.-length doc)))

(defn docOffsetFromLineCol
  "1-based (line, col) → doc char offset, clamped to the line's end and the doc's last line."
  [doc line1 col]
  (let [offs    (lineOffsets doc)
        line    (long (js/Math.max 1 (js/Math.min line1 (.-length offs))))
        base    (vs.core/aget offs (- line 1))
        lineEnd (-line-end doc offs line)]
    (long (js/Math.min (+ base (js/Math.max 0 col)) lineEnd))))

(defn lineColFromDocOffset
  "Doc char offset → 1-based {line col} (binary search over the line offsets)."
  [doc pos]
  (let [offs (lineOffsets doc)
        lo   (loop [lo 0 hi (- (.-length offs) 1)]
               (if (< lo hi)
                 (let [m (quot (+ (+ lo hi) 1) 2)]
                   (if (<= (vs.core/aget offs m) pos) (recur m hi) (recur lo (- m 1))))
                 lo))]
    (js-obj "line" (+ lo 1) "col" (- pos (vs.core/aget offs lo)))))

;; ── words ────────────────────────────────────────────────────────

(defn isWordChar
  "Word-char classification: [A-Za-z0-9_]. Matches native dblclick. A missing /
   empty char (past either end of the doc) is not a word char."
  [c]
  (if (not c) false
    (let [cc (.charCodeAt c 0)]
      (or (and (>= cc 48) (<= cc 57))
          (and (>= cc 65) (<= cc 90))
          (and (>= cc 97) (<= cc 122))
          (js/Object.is cc 95)))))

;; the one-byte string at byte i of doc, "" past either end — JS charAt over the doc's bytes; a String's `.charAt`
;; reads a char (UP1 A1), and this module's offsets are the doc's byte offsets
(defn- -char-at [doc i] (.slice doc i (+ i 1)))

(defn wordBoundaryLeft
  "Nearest word boundary to the left of pos: skip a run of non-word chars, then
   consume a run of word chars."
  [doc pos]
  (let [i0 (long (js/Math.min pos (.-length doc)))
        i1 (loop [i i0]
             (if (and (> i 0) (not (isWordChar (-char-at doc (- i 1))))) (recur (- i 1)) i))]
    (loop [i i1]
      (if (and (> i 0) (isWordChar (-char-at doc (- i 1)))) (recur (- i 1)) i))))

(defn wordBoundaryRight
  "Nearest word boundary to the right of pos. Symmetric with wordBoundaryLeft."
  [doc pos]
  (let [n  (.-length doc)
        i0 (long (js/Math.max 0 (js/Math.min pos n)))
        i1 (loop [i i0]
             (if (and (< i n) (not (isWordChar (-char-at doc i)))) (recur (+ i 1)) i))]
    (loop [i i1]
      (if (and (< i n) (isWordChar (-char-at doc i))) (recur (+ i 1)) i))))

(defn wordAt
  "Extent {from to} of the word enclosing pos (double-click). The anchor char is
   the one at pos, else the one before it; an empty span when neither is a word char."
  [doc pos]
  (let [n (.-length doc)]
    (if (or (< pos 0) (> pos n))
      (js-obj "from" pos "to" pos)
      (let [isWord (if (isWordChar (-char-at doc pos)) true
                     (if (> pos 0) (isWordChar (-char-at doc (- pos 1))) false))]
        (if (not isWord)
          (js-obj "from" pos "to" pos)
          (let [from (loop [f pos]
                       (if (and (> f 0) (isWordChar (-char-at doc (- f 1)))) (recur (- f 1)) f))
                to   (loop [t pos]
                       (if (and (< t n) (isWordChar (-char-at doc t))) (recur (+ t 1)) t))]
            (js-obj "from" from "to" to)))))))

(defn lineAt
  "Full line extent {from to} enclosing pos (triple-click)."
  [doc pos]
  (let [offs (lineOffsets doc)
        line (.-line (lineColFromDocOffset doc pos))]
    (js-obj "from" (vs.core/aget offs (- line 1)) "to" (-line-end doc offs line))))

(defn moveCursorVertical
  "Vertical cursor motion; dir is -1 for up, +1 for down. Preserves the column
   when the target line is long enough, else clamps to its end."
  [doc cur dir]
  (let [lc      (lineColFromDocOffset doc cur)
        line    (.-line lc)
        col     (.-col lc)
        offs    (lineOffsets doc)
        newLine (+ line dir)]
    (if (< newLine 1) 0
      (if (> newLine (.-length offs)) (.-length doc)
        (long (js/Math.min (+ (vs.core/aget offs (- newLine 1)) col) (-line-end doc offs newLine)))))))

;; ── high-level state transitions ─────────────────────────────────
;; Each returns {doc cursor anchor}; anchor is null once the selection collapses.

(defn- -sel
  "The ordered selection span {from to}; collapsed at the cursor when there is no
   anchor or the anchor sits on the cursor."
  [cursor anchor]
  (if (or (nil? anchor) (js/Object.is anchor cursor))
    (js-obj "from" cursor "to" cursor)
    (js-obj "from" (long (js/Math.min cursor anchor)) "to" (long (js/Math.max cursor anchor)))))

(defn- -edit [doc cursor] (js-obj "doc" doc "cursor" cursor "anchor" nil))

(defn- -delete-range [doc from to]
  (-edit (.concat (.slice doc 0 from) (.slice doc to)) from))

(defn insertText
  "Replace the selection (or insert at the cursor) with text; the cursor lands after it."
  [doc cursor anchor text]
  (let [s (-sel cursor anchor) from (.-from s) to (.-to s)]
    (-edit (.concat (.slice doc 0 from) text (.slice doc to)) (+ from (.-length text)))))

(defn deleteBackward
  "Delete the selection, else the char before the cursor; a no-op at offset 0."
  [doc cursor anchor]
  (let [s (-sel cursor anchor) from (.-from s) to (.-to s)]
    (if (not (js/Object.is from to)) (-delete-range doc from to)
      (if (js/Object.is cursor 0) (-edit doc cursor)
        (-edit (.concat (.slice doc 0 (- cursor 1)) (.slice doc cursor)) (- cursor 1))))))

(defn deleteForward
  "Delete the selection, else the char after the cursor; a no-op at the end."
  [doc cursor anchor]
  (let [s (-sel cursor anchor) from (.-from s) to (.-to s)]
    (if (not (js/Object.is from to)) (-delete-range doc from to)
      (if (>= cursor (.-length doc)) (-edit doc cursor)
        (-edit (.concat (.slice doc 0 cursor) (.slice doc (+ cursor 1))) cursor)))))

(defn deleteWordBackward
  "Delete the selection, else back to the previous word boundary."
  [doc cursor anchor]
  (let [s (-sel cursor anchor) from (.-from s) to (.-to s)]
    (if (not (js/Object.is from to)) (-delete-range doc from to)
      (let [start (wordBoundaryLeft doc cursor)]
        (-edit (.concat (.slice doc 0 start) (.slice doc cursor)) start)))))

(defn deleteWordForward
  "Delete the selection, else forward to the next word boundary."
  [doc cursor anchor]
  (let [s (-sel cursor anchor) from (.-from s) to (.-to s)]
    (if (not (js/Object.is from to)) (-delete-range doc from to)
      (let [end (wordBoundaryRight doc cursor)]
        (-edit (.concat (.slice doc 0 cursor) (.slice doc end)) cursor)))))

(defn- -opt
  "A boolean option off a plain opts object (absent / nil opts → false)."
  [opts k]
  (if (nil? opts) false (js/Boolean (vs.core/aget opts k))))

(defn- -target
  "The cursor a direction lands on; the cursor itself for an unknown direction (no-op)."
  [doc cursor direction byWord]
  (if (js/Object.is direction "left")
    (if byWord (wordBoundaryLeft doc cursor) (long (js/Math.max 0 (- cursor 1))))
    (if (js/Object.is direction "right")
      (if byWord (wordBoundaryRight doc cursor) (long (js/Math.min (.-length doc) (+ cursor 1))))
      (if (js/Object.is direction "up") (moveCursorVertical doc cursor -1)
        (if (js/Object.is direction "down") (moveCursorVertical doc cursor 1)
          (if (js/Object.is direction "home-line")
            (let [offs (lineOffsets doc) line (.-line (lineColFromDocOffset doc cursor))]
              (vs.core/aget offs (- line 1)))
            (if (js/Object.is direction "end-line")
              (let [offs (lineOffsets doc) line (.-line (lineColFromDocOffset doc cursor))]
                (-line-end doc offs line))
              (if (js/Object.is direction "home-doc") 0
                (if (js/Object.is direction "end-doc") (.-length doc)
                  cursor)))))))))

(defn moveCursor
  "Arrow / home / end motion. direction ∈ left · right · up · down · home-line ·
   end-line · home-doc · end-doc; opts {extend byWord}. Returns {cursor anchor}, or
   null when the cursor does not move. With extend the anchor is kept (or set to
   the old cursor), and dropped again when it lands on the new cursor."
  ([doc cursor anchor direction] (moveCursor doc cursor anchor direction nil))
  ([doc cursor anchor direction opts]
   (let [extend    (-opt opts "extend")
         byWord    (-opt opts "byWord")
         newCursor (-target doc cursor direction byWord)]
     (if (js/Object.is newCursor cursor)
       nil
       (let [newAnchor (if extend
                         (let [a (if (nil? anchor) cursor anchor)]
                           (if (js/Object.is a newCursor) nil a))
                         nil)]
         (js-obj "cursor" newCursor "anchor" newAnchor))))))

(defn selectAll
  "The whole doc selected: cursor at the end, anchor at 0."
  [doc]
  (js-obj "cursor" (.-length doc) "anchor" 0))

(defn selectionText
  "The selected text (empty when collapsed)."
  [doc cursor anchor]
  (let [s (-sel cursor anchor)]
    (.slice doc (.-from s) (.-to s))))
