(ns veil.text-render
  "Veil's text-mode renderer: an editor view drawn as a terminal frame — what each screen row shows and where the
   cursor is — and the bytes that put a frame on a terminal. Nothing here does IO: a program writes the bytes
   (vs.term.io/write!), so one renderer, running inside the compiled program, serves every host — the terminal of
   the wasmtime and Node hosts, and xterm.js in the browser host. No DOM.

   A frame is a value: {:size [rows cols] :rows [row ...] :cursor [row col]}. Rows count from 0; each row is a
   vector of segments [style bytes] whose cells sum to exactly `cols` — style nil (text), :gutter (line numbers),
   :selection or :status. The last row is the status line. `paint` draws a whole frame; `repaint` draws only the
   rows that differ from the frame already on the screen, and the cursor.

   Units. Document offsets count UTF-8 bytes (veil.text); the screen counts cells. A tab advances to the next tab
   stop, a control byte is drawn as ^X (two cells), a byte that starts no character as U+FFFD, East Asian wide
   characters take two cells and combining marks none (vs.term.lineedit/cp-width). Every offset becomes a cell
   column here and nowhere else. A view made by `terminal-view` measures heights in rows — veil.heightmap's oracle
   at one row per line — so its :scroll-top is the number of lines above the screen and its :client-height the
   number of text rows; :scroll-left, the cells scrolled off the left edge, is this renderer's own key on the view.

   Text is joined with `bytes`, never `str`: a line is any byte string, and `str` renders a 0x01-led one as a symbol
   (vs/docs/abi.md, Bytes). A user namespace: a line is read by byte through the host methods (.-length, .slice,
   .charCodeAt); the join is `vs.core/bytes` and the one-byte string `vs.core/byte` (core.clj's `bytes` is a byte-array cast and
   its `byte` a checked cast)."
  (:require [veil.text :as t]
            [veil.selection :as sel]
            [veil.heightmap :as hm]
            [veil.view :as v]
            [vs.term.lineedit :as le]))

(def esc (vs.core/byte 27))
(def replacement-char (vs.core/bytes (vs.core/byte 0xEF) (vs.core/byte 0xBF) (vs.core/byte 0xBD)))

;; ── the terminal view ──────────────────────────────────────────────

(def oracle
  "one row per line, one cell per character: veil.heightmap's units become the terminal's"
  (hm/make-oracle 1 1))

(defn terminal-view
  "the view measured in terminal units, `text-rows` rows of text visible"
  [view text-rows]
  (let [lines (t/text-lines (:doc (:state view)))]
    (v/view-resize (assoc view
                          :oracle oracle
                          :height-map (hm/heightmap-for-doc lines oracle)
                          :scroll-left (or (:scroll-left view) 0))
                   text-rows)))

(defn top-line
  "the document line on the first screen row (1-based)"
  [view]
  (hm/line-at-height (:height-map view) (:scroll-top view)))

(defn line-number
  "the 1-based number of the line holding byte offset pos (veil.text/line-number-at: one descent, no line built)"
  [doc pos]
  (t/line-number-at doc pos))

(defn cursor-offset
  "the byte offset of the view's main cursor (the head of the main selection range). Not `cursor-pos`: that name
   is an emitter intrinsic in every namespace (vs.jit-wasm/w5-intrinsic-callee?), and a call to a fn so named
   is lowered as the reader's cursor read"
  [view]
  (sel/range-head (sel/selection-main (:selection (:state view)))))

;; ── cells ──────────────────────────────────────────────────────────

(defn- cont-byte? [b] (and (>= b 0x80) (< b 0xC0)))

(defn- char-len
  "the bytes of the character at byte i of s (n its length): its UTF-8 length, or 1 for a byte that starts none"
  [s i n]
  (let [L (le/utf8-len (.charCodeAt s i))]
    (if (or (= L 1) (> (+ i L) n))
      1
      (loop [k 1]
        (cond (>= k L) L
              (cont-byte? (.charCodeAt s (+ i k))) (recur (inc k))
              :else 1)))))

(def ^:private blanks (vs.core/bytes "                                                                "
                             "                                                                "))

(defn- spaces
  "n spaces: a slice of a blank row, not one string per space"
  [n]
  (if (> n 0)
    (loop [s blanks] (if (>= (.-length s) n) (.slice s 0 n) (recur (vs.core/bytes s s))))
    ""))

(defn- cell-width
  "the cells the character cp (its UTF-8 bytes) takes at cell column col"
  [cp col tab-width]
  (let [b (.charCodeAt cp 0)]
    (cond
      (= b 9) (- tab-width (mod col tab-width))
      (= 1 (.-length cp)) (if (or (= b 127) (< b 32)) 2 1)
      :else (let [c (le/cp-value cp)]
              (if (and (>= c 0x80) (< c 0xA0)) 1 (le/cp-width cp))))))

(defn- cell-bytes
  "what is drawn for the character cp (its UTF-8 bytes) at cell column col"
  [cp col tab-width]
  (let [b (.charCodeAt cp 0)]
    (cond
      (= b 9) (spaces (- tab-width (mod col tab-width)))
      (= 1 (.-length cp)) (cond (= b 127) "^?"
                             (< b 32) (vs.core/bytes "^" (vs.core/byte (+ b 64)))
                             (>= b 128) replacement-char
                             :else cp)
      :else (let [c (le/cp-value cp)]
              (if (and (>= c 0x80) (< c 0xA0)) replacement-char cp)))))

(defn- glyph
  "how the character cp (its UTF-8 bytes) is drawn at cell column col: [bytes cells]"
  [cp col tab-width]
  [(cell-bytes cp col tab-width) (cell-width cp col tab-width)])

(defn- as-is?
  "is the character cp of several bytes drawn as its own bytes (every one but a C1 control)?"
  [cp]
  (let [c (le/cp-value cp)] (not (and (>= c 0x80) (< c 0xA0)))))

(defn line-cells
  "a line of text as terminal cells: a vector of [offset col bytes cells], one per character — its byte offset in
   the line, the cell column it starts at, what is drawn and how many cells that takes"
  [text tab-width]
  (let [n (.-length text)
        tw (max 1 tab-width)]
    (loop [i 0 col 0 out []]
      (if (>= i n)
        out
        (let [L (char-len text i n)
              [g w] (glyph (.slice text i (+ i L)) col tw)]
          (recur (+ i L) (+ col w) (conj out [i col g w])))))))

(defn cells-width
  "the cells a line spans"
  [cells]
  (if (empty? cells)
    0
    (let [[_ col _ w] (peek cells)] (+ col w))))

(defn offset->col
  "the cell column of byte offset off in a line: the column of the first character at or after it (the line's
   width past its last character)"
  [cells off]
  (loop [i 0]
    (if (>= i (count cells))
      (cells-width cells)
      (let [[o col] (nth cells i)]
        (if (>= o off) col (recur (inc i)))))))

(defn clip
  "what columns [a, b) of a line show, as exactly b - a cells: a character cut by either edge is drawn as spaces,
   a zero-width mark goes with the character before it, and past the line's end is blank"
  [cells a b]
  (let [n (count cells)]
    (loop [i 0 at a out []]
      (if (>= i n)
        (apply vs.core/bytes (conj out (spaces (- b at))))
        (let [[_ col g w] (nth cells i)]
          (cond
            (= w 0) (recur (inc i) at (if (and (> col a) (<= col b)) (conj out g) out))
            (>= col b) (apply vs.core/bytes (conj out (spaces (- b at))))
            (<= (+ col w) a) (recur (inc i) at out)
            (< col a) (recur (inc i) (+ col w) (conj out (spaces (- (+ col w) a))))
            (> (+ col w) b) (apply vs.core/bytes (conj out (spaces (- b at))))
            :else (recur (inc i) (+ col w) (conj out g))))))))

;; ── cells, streamed ────────────────────────────────────────────────
;; What a frame needs of a line — a column, a width, a clip — walked over the line's bytes: line-cells builds a vector
;; per character, ~12 KiB of slab each, and a compiled program never frees what it builds (vs/docs/architecture.md,
;; Memory), so a frame drawn from cells cost megabytes and a few hundred keys filled the slab. Each walk answers
;; exactly what its cells counterpart answers (src/edit/text_render_test.vs, the-streamed-cells-are-the-cells).

(defn text-col
  "the cell column of byte offset off in a line of text: (offset->col (line-cells text tab-width) off), walked"
  [text tab-width off]
  (let [n (.-length text)
        tw (max 1 tab-width)]
    (loop [i 0 col 0]
      (if (or (>= i n) (>= i off))
        col
        (let [L (char-len text i n)
              b (.charCodeAt text i)]
          (recur (+ i L)
                 (+ col (if (and (= L 1) (>= b 32) (< b 127)) 1 (cell-width (.slice text i (+ i L)) col tw)))))))))

(defn text-width
  "the cells a line of text spans: (cells-width (line-cells text tab-width)), walked"
  [text tab-width]
  (text-col text tab-width (.-length text)))

(defn- run-to [out text rs i] (if (< rs 0) out (vs.core/bytes out (.slice text rs i))))

(defn text-clip
  "columns [a, b) of a line of text as exactly b - a cells: (clip (line-cells text tab-width) a b), walked — a run of
   characters drawn as themselves is one slice of the line"
  [text tab-width a b]
  (let [n (.-length text)
        tw (max 1 tab-width)]
    ;; at: the column drawn to; rs: where the open run of characters drawn as themselves began (-1: none)
    (loop [i 0 col 0 at a rs -1 out ""]
      (if (>= i n)
        (vs.core/bytes (run-to out text rs n) (spaces (- b at)))
        (let [L (char-len text i n)
              c0 (.charCodeAt text i)
              plain (and (= L 1) (>= c0 32) (< c0 127))
              cp (if plain "" (.slice text i (+ i L)))
              w (if plain 1 (cell-width cp col tw))
              self (or plain (and (> L 1) (as-is? cp)))]
          (cond
            (= w 0) (if (and (> col a) (<= col b))
                      (recur (+ i L) col at (if (< rs 0) i rs) out)
                      (recur (+ i L) col at -1 (run-to out text rs i)))
            (>= col b) (vs.core/bytes (run-to out text rs i) (spaces (- b at)))
            (<= (+ col w) a) (recur (+ i L) (+ col w) at -1 (run-to out text rs i))
            (< col a) (recur (+ i L) (+ col w) (+ col w) -1 (vs.core/bytes (run-to out text rs i) (spaces (- (+ col w) a))))
            (> (+ col w) b) (vs.core/bytes (run-to out text rs i) (spaces (- b at)))
            self (recur (+ i L) (+ col w) (+ col w) (if (< rs 0) i rs) out)
            :else (recur (+ i L) (+ col w) (+ col w) -1
                         (vs.core/bytes (run-to out text rs i) (cell-bytes cp col tw)))))))))

(defn fit
  "the text s in exactly n cells: cut at a character, or padded with spaces (a tab as one space)"
  [s n]
  (text-clip s 1 0 n))

;; ── geometry ───────────────────────────────────────────────────────

(defn- gutter-width
  "the line-number gutter's cells for a document of n lines: the digits (at least 3) and one space"
  [n]
  (inc (max 3 (count (str n)))))

(defn- gutter-cells
  "geometry's :gutter: the gutter's width, 0 when opts :gutter is false or the screen is too narrow for one"
  [view cols opts]
  (let [gw (gutter-width (t/text-lines (:doc (:state view))))]
    (if (and (not= false (:gutter opts)) (>= cols (+ gw 8))) gw 0)))

(defn geometry
  "the screen's layout for a view on a rows x cols terminal: {:text-rows :gutter :text-cols} — the rows above the
   status line, the gutter's width (0 when opts :gutter is false, or the screen is too narrow for one) and the
   cells left for text"
  [view rows cols opts]
  (let [gw (gutter-cells view cols opts)]
    {:text-rows (max 1 (dec rows))
     :gutter gw
     :text-cols (max 1 (- cols gw))}))

(defn tab-width-of
  "opts' :tab-width, 4 by default"
  [opts]
  (max 1 (or (:tab-width opts) 4)))

(defn follow
  "the view scrolled the least that puts its cursor on a rows x cols screen: whole lines vertically (veil.view's
   :scroll-top, through view-scroll), cells horizontally (:scroll-left) — the view itself when it already does"
  [view rows cols opts]
  (let [text-rows (max 1 (dec rows))
        text-cols (max 1 (- cols (gutter-cells view cols opts)))
        doc (:doc (:state view))
        head (cursor-offset view)
        ln (line-number doc head)
        top0 (top-line view)
        top (cond (< ln top0) ln
                  (>= ln (+ top0 text-rows)) (inc (- ln text-rows))
                  :else top0)
        c (text-col (t/line-text doc ln) (tab-width-of opts) (- head (t/line-start doc ln)))
        left0 (or (:scroll-left view) 0)
        left (cond (< c left0) c
                   (>= c (+ left0 text-cols)) (inc (- c text-cols))
                   :else left0)]
    (if (and (= (dec top) (:scroll-top view)) (= left (:scroll-left view)))
      view
      (assoc (v/view-scroll view (dec top)) :scroll-left left))))

;; ── the frame ──────────────────────────────────────────────────────

(defn- any-selected?
  "does any of the selection's ranges cover text?"
  [ranges]
  (loop [i 0]
    (cond (>= i (count ranges)) false
          (sel/range-empty? (nth ranges i)) (recur (inc i))
          :else true)))

(defn- selected-spans
  "the cell spans [c0 c1) the selection covers on a line ({:from :to :text} in document offsets); a selected line
   break is one cell past the text"
  [ranges line tw]
  (let [from (:from line) to (:to line) text (:text line)]
    (loop [i 0 out []]
      (if (>= i (count ranges))
        out
        (let [r (nth ranges i)]
          (recur (inc i)
                 (if (and (not (sel/range-empty? r)) (<= (:from r) to) (> (:to r) from))
                   (let [c0 (text-col text tw (- (max (:from r) from) from))
                         c1 (+ (text-col text tw (- (min (:to r) to) from)) (if (> (:to r) to) 1 0))]
                     (if (< c0 c1) (conj out [c0 c1]) out))
                   out)))))))

(defn- text-segments
  "columns [left, left + width) of a line of text as segments, the selected spans drawn as :selection"
  [text tw spans left width]
  (let [right (+ left width)]
    (loop [i 0 at left out []]
      (if (>= i (count spans))
        (if (< at right) (conj out [nil (text-clip text tw at right)]) out)
        (let [[s0 s1] (nth spans i)
              s0 (max at (min s0 right))
              s1 (max s0 (min s1 right))]
          (recur (inc i) s1
                 (cond-> out
                   (> s0 at) (conj [nil (text-clip text tw at s0)])
                   (> s1 s0) (conj [:selection (text-clip text tw s0 s1)]))))))))

(defn- pad-left [s n] (vs.core/bytes (spaces (- n (.-length s))) s))

(defn status-line
  "the status row's text in exactly cols cells: `left` left-aligned, `right` right-aligned — `right` kept whole
   and `left` cut when the row is too narrow for both"
  [left right cols]
  (let [wr (text-width right 1)]
    (if (<= wr cols)
      (vs.core/bytes (fit left (- cols wr)) right)
      (fit right cols))))

(defn- text-row
  "the screen row of line ln: the gutter, then columns [left, left + text-cols) of the line with the spans of the
   selection's ranges (nil: none covers text); blank past the document's end. Seven parameters: a call of nine or
   more takes the spread path here, ~28 KiB a call."
  [doc ln gutter text-cols left tw ranges]
  (if (> ln (t/text-lines doc))
    [[nil (spaces (+ gutter text-cols))]]
    (let [text (t/line-text doc ln)]
      (if ranges
        (let [segs (text-segments text tw (selected-spans ranges (t/text-line doc ln) tw) left text-cols)]
          (if (> gutter 0) (into [[:gutter (vs.core/bytes (pad-left (str ln) (dec gutter)) " ")]] segs) segs))
        (let [s (text-clip text tw left (+ left text-cols))]
          (if (> gutter 0) [[:gutter (vs.core/bytes (pad-left (str ln) (dec gutter)) " ")] [nil s]] [[nil s]]))))))

(defn- same-line?
  "is line ln of doc the line ln of pdoc — the same string, not an equal one (an edit replaces the lines it touches;
   the tree shares the rest), or past both documents' ends?"
  [doc lines pdoc ln]
  (if (identical? doc pdoc)
    true
    (let [plines (t/text-lines pdoc)]
      (cond (and (> ln lines) (> ln plines)) true
            (or (> ln lines) (> ln plines)) false
            :else (identical? (t/line-text doc ln) (t/line-text pdoc ln))))))

(defn frame
  "the screen for a view (a terminal-view) on a rows x cols terminal: {:size [rows cols] :rows [row ...] :cursor
   [row col] :basis [...]}. opts: :tab-width (4) · :gutter (line numbers; true) · :title (the status line's left text:
   the file) · :message (after the title) · :prev (the frame on the screen: a row it drew that would be drawn the same
   now is that row, not a copy). The status line's right side is the cursor's line and character column."
  [view rows cols opts]
  (let [gutter (gutter-cells view cols opts)
        text-rows (max 1 (dec rows))
        text-cols (max 1 (- cols gutter))
        tw (tab-width-of opts)
        state (:state view)
        doc (:doc state)
        lines (t/text-lines doc)
        ranges (:ranges (:selection state))
        spans? (any-selected? ranges)
        top (top-line view)
        left (or (:scroll-left view) 0)
        head (cursor-offset view)
        cur-ln (line-number doc head)
        ;; the previous frame's rows serve when it drew the same columns, gutter and tab stops with no selection
        ;; (its :basis read by nth: destructuring a vector costs a seq here)
        prev (:prev opts)
        basis (:basis prev)
        reuse? (and (some? basis) (not spans?) (not (nth basis 6)) (= left (nth basis 2)) (= tw (nth basis 3))
                    (= gutter (nth basis 4)) (= text-cols (nth basis 5)))
        pdoc (when reuse? (nth basis 0))
        ptop (when reuse? (nth basis 1))
        prows (:rows prev)
        sel-ranges (when spans? ranges)
        cur-text (t/line-text doc cur-ln)
        cur-off (- head (t/line-start doc cur-ln))
        c (text-col cur-text tw cur-off)
        ch (inc (t/char-column cur-text cur-off))
        crow (max 0 (min (dec text-rows) (- cur-ln top)))
        ccol (max 0 (min (dec cols) (+ gutter (- c left))))
        title (or (:title opts) "")
        message (:message opts)
        status (status-line (if message (vs.core/bytes " " title "  " message) (vs.core/bytes " " title))
                            (vs.core/bytes "Ln " (str cur-ln) ", Col " (str ch) " ")
                            cols)]
    ;; the rows by a loop into a transient, not mapv: a closure over this many locals costs ~20 KiB a call here
    {:size [rows cols]
     :rows (persistent!
             (loop [r 0 out (transient [])]
               (if (> r text-rows)
                 out
                 (recur (inc r)
                        (conj! out
                               (if (= r text-rows)
                                 [[:status status]]
                                 (let [ln (+ top r)
                                       k (if reuse? (- ln ptop) -1)]
                                   (if (and (>= k 0) (< k (dec (count prows))) (same-line? doc lines pdoc ln))
                                     (nth prows k)
                                     (text-row doc ln gutter text-cols left tw sel-ranges)))))))))
     :cursor [crow ccol]
     :basis [doc top left tw gutter text-cols spans?]}))

(defn row-text
  "the text of row r of frame f, its styles dropped"
  [f r]
  (apply vs.core/bytes "" (mapv second (nth (:rows f) r))))

;; ── bytes for a terminal ───────────────────────────────────────────

(def enter-screen
  "the session's start: the alternate screen, bracketed paste on (a paste arrives as one insertion)"
  (vs.core/bytes esc "[?1049h" esc "[?2004h"))

(def leave-screen
  "the session's end: bracketed paste off, colors reset, the main screen back as it was"
  (vs.core/bytes esc "[?2004l" esc "[0m" esc "[?1049l"))

(defn- cup [r c] (vs.core/bytes esc "[" (str (inc r)) ";" (str (inc c)) "H"))

;; Every key repaints, and a compiled program never frees what a repaint builds: the bytes are joined from strings and
;; from vectors mapv builds (a vector grown by conj copies its tail at every step), and a segment is read by nth (a
;; destructuring binding builds a seq).

(defn- seg-bytes [seg]
  (let [style (nth seg 0) s (nth seg 1)]
    (case style
      :gutter (vs.core/bytes esc "[2m" s esc "[22m")
      :selection (vs.core/bytes esc "[7m" s esc "[27m")
      :status (vs.core/bytes esc "[7m" s esc "[27m")
      s)))

(defn- row-bytes [r row]
  (loop [i 0 out (cup r 0)]
    (if (< i (count row)) (recur (inc i) (vs.core/bytes out (seg-bytes (nth row i)))) out)))

(defn- cursor-bytes [f]
  (let [cur (:cursor f)] (vs.core/bytes (cup (nth cur 0) (nth cur 1)) esc "[?25h")))

(def ^:private clear-screen
  "a paint's start: the cursor hidden while drawing, colors reset, the screen cleared"
  (vs.core/bytes esc "[?25l" esc "[0m" esc "[H" esc "[2J"))

(defn paint
  "the bytes that draw frame f from scratch: the cursor hidden while drawing, the screen cleared, every row, the
   cursor placed and shown"
  [f]
  (let [rows (:rows f)]
    (vs.core/bytes clear-screen
           (apply vs.core/bytes (mapv (fn [r] (row-bytes r (nth rows r))) (range (count rows))))
           (cursor-bytes f))))

(defn repaint
  "the bytes that turn the screen from frame prev (nil: unknown) into frame f — a whole paint when there is no
   prev or the size changed, else only the rows that differ, then the cursor; \"\" when nothing changed"
  [prev f]
  (if (or (nil? prev) (not= (:size prev) (:size f)))
    (paint f)
    (let [rows (:rows f) old (:rows prev)
          changed (apply vs.core/bytes (mapv (fn [r] (let [row (nth rows r)] (if (= row (nth old r)) "" (row-bytes r row))))
                                     (range (count rows))))]
      (if (and (= "" changed) (= (:cursor prev) (:cursor f)))
        ""
        (vs.core/bytes esc "[?25l" changed (cursor-bytes f))))))
