(ns vs.term.lineedit
  "vs.term.lineedit — the line editor of the VS terminal layer: full line editing, implemented in the guest, identical
   on every host (vs/term/ARCHITECTURE.md). The host only pumps bytes; a line is edited once, here.

   The core is IO-free: an editor is a value, `feed` takes it and a chunk of input bytes and answers the next value,
   whose :out holds the bytes to write (one redraw per chunk — one write, no paint tearing) and whose :done says
   whether the line ended. `read-line!` is the driver: it pumps `feed` through an io map {:read (fn [] chunk-or-nil)
   :write (fn [s])} — vs.term.io's arms in a program, a fixed byte list in a test.

   Keys (emacs/readline bindings; the full table is vs/term/ARCHITECTURE.md):
     insert · Backspace · Delete/C-d · Left/Right/C-b/C-f · Home/End/C-a/C-e · M-b/M-f/C-Left/C-Right (word)
     C-w (kill whitespace word) · M-Backspace (kill word) · M-d (kill word forward) · C-k · C-u · C-y (yank)
     C-t (transpose) · Up/Down (line within a multi-line input, else history) · C-p/C-n (history) · Tab (completion)
     Enter (accept when the input is complete, else a newline) · M-Enter (newline) · C-l (clear) · C-c (cancel the
     line: a fresh prompt, the session survives) · C-d on an empty line (end of input) · bracketed paste.
   In-band events on the same byte stream: ESC [ 8 ; rows ; cols t is a resize (the host's report).

   The completion seam: (:complete opts) is (fn [prefix] candidates) — prefix is the symbol text before the cursor,
   candidates a seq of strings, each replacing the prefix. The multi-line seam: (:complete? opts) is
   (fn [text] bool) — Enter accepts when it answers true, else inserts a newline (`balanced?` is the default).
   The history seam: (:history opts) seeds it (oldest first); (:history ed) is the history after each line.

   Input is BYTES: a byte string is read by .charCodeAt / .-length / .slice; a code point is a string of its UTF-8
   bytes, the buffer a vector of them (its count the code points), and display columns come from cp-width."
  {:vs/lang true}
  (:require [clojure.string :as str]))

;; ── bytes and code points ───────────────────────────────────────────────────────────────────────────────────────

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  join)

(defn- b-at [s i] (.charCodeAt s i))

(def esc (vs.core/byte 27))   ;; one-byte strings are vs.core/byte (a user namespace's `byte` is Clojure's cast)
(def replacement-char (vs.core/rt-bytes (vs.core/rt-bytes (vs.core/byte 0xEF) (vs.core/byte 0xBF)) (vs.core/byte 0xBD)))

(defn utf8-len
  "the byte length of a UTF-8 sequence whose first byte is b (a byte that cannot lead one: 1)"
  [b]
  (cond (< b 0x80) 1
        (< b 0xC2) 1
        (< b 0xE0) 2
        (< b 0xF0) 3
        (< b 0xF5) 4
        :else 1))

(defn- cont-byte? [b] (and (>= b 0x80) (< b 0xC0)))

(defn- valid-seq?
  [s i n]
  (loop [k 1]
    (cond (>= k n) true
          (cont-byte? (b-at s (+ i k))) (recur (inc k))
          :else false)))

(defn split-cps
  "the byte string s as a vector of code points, each a string of its UTF-8 bytes; a malformed or truncated
   sequence becomes U+FFFD"
  [s]
  (let [n (.-length s)]
    (loop [i 0 out []]
      (if (>= i n)
        out
        (let [b (b-at s i) L (utf8-len b)]
          (cond
            (and (= L 1) (>= b 0x80)) (recur (inc i) (conj out replacement-char))
            (> (+ i L) n) (recur n (conj out replacement-char))
            (valid-seq? s i L) (recur (+ i L) (conj out (.slice s i (+ i L))))
            :else (recur (inc i) (conj out replacement-char))))))))

(defn cp-value
  "the code point of a one-code-point UTF-8 string"
  [cp]
  (let [n (.-length cp) b0 (b-at cp 0)]   ; the code point's byte count
    (cond (= n 1) b0
          (= n 2) (bit-or (bit-shift-left (bit-and b0 0x1F) 6) (bit-and (b-at cp 1) 0x3F))
          (= n 3) (bit-or (bit-or (bit-shift-left (bit-and b0 0x0F) 12)
                                  (bit-shift-left (bit-and (b-at cp 1) 0x3F) 6))
                          (bit-and (b-at cp 2) 0x3F))
          :else (bit-or (bit-or (bit-shift-left (bit-and b0 0x07) 18)
                                (bit-shift-left (bit-and (b-at cp 1) 0x3F) 12))
                        (bit-or (bit-shift-left (bit-and (b-at cp 2) 0x3F) 6)
                                (bit-and (b-at cp 3) 0x3F))))))

(defn- in? [c lo hi] (and (>= c lo) (<= c hi)))

(defn cp-width
  "the terminal columns a code point takes: 0 for combining marks and joiners, 2 for East Asian wide and emoji,
   1 otherwise (a tab is drawn as one space)"
  [cp]
  (let [c (cp-value cp)]
    (cond
      (< c 0x300) 1
      (or (in? c 0x300 0x36F) (in? c 0x1AB0 0x1AFF) (in? c 0x1DC0 0x1DFF) (in? c 0x20D0 0x20FF)
          (in? c 0xFE20 0xFE2F) (in? c 0xFE00 0xFE0F) (= c 0x200B) (= c 0x200C) (= c 0x200D)) 0
      (or (in? c 0x1100 0x115F) (in? c 0x2E80 0x303E) (in? c 0x3041 0x33FF) (in? c 0x3400 0x4DBF)
          (in? c 0x4E00 0x9FFF) (in? c 0xA000 0xA4CF) (in? c 0xAC00 0xD7A3) (in? c 0xF900 0xFAFF)
          (in? c 0xFE30 0xFE4F) (in? c 0xFF00 0xFF60) (in? c 0xFFE0 0xFFE6) (in? c 0x1F300 0x1F64F)
          (in? c 0x1F900 0x1F9FF) (in? c 0x20000 0x3FFFD)) 2
      :else 1)))

(defn display-width
  "the columns the string s takes on a terminal; CSI escape sequences (colors) take none"
  [s]
  (let [cps (split-cps s) n (count cps)]
    (loop [i 0 w 0]
      (if (>= i n)
        w
        (let [cp (nth cps i)]
          (if (and (= cp esc) (< (inc i) n) (= "[" (nth cps (inc i))))
            (let [j (loop [j (+ i 2)]
                      (if (and (< j n) (let [c (cp-value (nth cps j))] (in? c 0x20 0x3F))) (recur (inc j)) j))]
              (recur (inc j) w))
            (recur (inc i) (+ w (cp-width cp)))))))))

;; ── the key decoder: bytes -> keys, in-band events included ─────────────────────────────────────────────────────

(defn- find-sub
  "the byte index of pat in s at or after from, -1 when absent"
  [s pat from]
  (let [j (__vs-rt-str-find s pat from)] (if (nil? j) -1 j)))

(defn- parse-params
  "a CSI parameter string \"8;24;80\" -> [8 24 80] (an empty field -> 0)"
  [p]
  (loop [i 0 cur 0 out []]
    (if (>= i (.-length p))
      (conj out cur)
      (let [b (b-at p i)]
        (cond (= b 59) (recur (inc i) 0 (conj out cur))
              (in? b 48 57) (recur (inc i) (+ (* cur 10) (- b 48)) out)
              :else (recur (inc i) cur out))))))

(defn- csi-key
  "the key a CSI sequence ESC [ <params> <final> names"
  [params final]
  (let [mods (cond (= params "1;5") :ctrl (= params "1;3") :meta :else nil)]
    (case final
      "A" (if (= mods :ctrl) :C-up :up)
      "B" (if (= mods :ctrl) :C-down :down)
      "C" (cond (= mods :ctrl) :C-right (= mods :meta) :M-right :else :right)
      "D" (cond (= mods :ctrl) :C-left (= mods :meta) :M-left :else :left)
      "H" :home
      "F" :end
      "Z" :S-tab
      "t" (let [ps (parse-params params)]
            (if (and (= 3 (count ps)) (= 8 (nth ps 0)) (> (nth ps 1) 0) (> (nth ps 2) 0))
              [:resize (nth ps 1) (nth ps 2)]
              :unknown))
      "~" (case params
            "1" :home "7" :home "4" :end "8" :end
            "3" :delete "2" :insert "5" :page-up "6" :page-down
            "3;5" :M-d
            "200" :paste-start "201" :paste-end
            :unknown)
      :unknown)))

(def ctrl-keys
  {1 :C-a 2 :C-b 3 :C-c 4 :C-d 5 :C-e 6 :C-f 7 :C-g 11 :C-k 12 :C-l 14 :C-n 15 :C-o 16 :C-p 17 :C-q
   18 :C-r 19 :C-s 20 :C-t 21 :C-u 22 :C-v 23 :C-w 24 :C-x 25 :C-y 26 :C-z 31 :C-_})

(defn- ascii-key
  "the key of a byte below 0x80 that is not ESC"
  [b s i]
  (cond
    (or (= b 13) (= b 10)) :enter
    (or (= b 127) (= b 8)) :backspace
    (= b 9) :tab
    (< b 32) (get ctrl-keys b :unknown)
    :else [:char (.slice s i (inc i))]))

(defn next-key
  "decodes one key of byte string s at index i -> [key next-index], or nil when s holds only part of one (the rest
   arrives in a later chunk). A key is a keyword (:enter :up :C-a :M-b …), [:char cp], [:resize rows cols] or
   :paste-start. ESC is the meta prefix (ESC b is M-b), so a lone ESC at the end of the bytes waits for its key."
  [s i]
  (let [n (.-length s) b (b-at s i)]
    (cond
      (= b 27)
      (if (>= (inc i) n)
        nil
        (let [b1 (b-at s (inc i))]
          (cond
            (= b1 91)                                          ;; [ : CSI
            (let [j (loop [j (+ i 2)] (if (and (< j n) (in? (b-at s j) 0x20 0x3F)) (recur (inc j)) j))]
              (cond (>= j n) nil
                    (in? (b-at s j) 0x40 0x7E) [(csi-key (.slice s (+ i 2) j) (.slice s j (inc j))) (inc j)]
                    :else [:unknown j]))
            (= b1 79)                                          ;; O : SS3
            (if (>= (+ i 2) n)
              nil
              [(case (.slice s (+ i 2) (+ i 3)) "A" :up "B" :down "C" :right "D" :left "H" :home "F" :end :unknown)
               (+ i 3)])
            (= b1 27) [:esc (inc i)]
            (or (= b1 13) (= b1 10)) [:M-enter (+ i 2)]
            (or (= b1 127) (= b1 8)) [:M-backspace (+ i 2)]
            (in? b1 32 126) [(keyword (str "M-" (.slice s (inc i) (+ i 2)))) (+ i 2)]
            :else [:esc (inc i)])))

      (< b 0x80) [(ascii-key b s i) (inc i)]

      :else
      (let [L (utf8-len b)]
        (cond (= L 1) [[:char replacement-char] (inc i)]
              (> (+ i L) n) nil
              (valid-seq? s i L) [[:char (.slice s i (+ i L))] (+ i L)]
              :else [[:char replacement-char] (inc i)])))))

(def paste-end (str esc "[201~"))

(defn- paste-text
  "pasted bytes as the text to insert: CR LF and CR become \\n, other control bytes but tab are dropped"
  [s]
  (loop [i 0 out []]
    (if (>= i (.-length s))
      (join out)
      (let [b (b-at s i)]
        (if (= b 13)
          (if (and (< (inc i) (.-length s)) (= 10 (b-at s (inc i))))
            (recur (+ i 2) (conj out "\n"))
            (recur (inc i) (conj out "\n")))
          (recur (inc i) (if (or (>= b 32) (= b 9) (= b 10)) (conj out (.slice s i (inc i))) out)))))))

;; ── the editor value ────────────────────────────────────────────────────────────────────────────────────────────

(defn balanced?
  "the default multi-line test: every ( [ { outside strings, comments and character literals is closed (more
   closers than openers counts as complete — the reader reports it)"
  [text]
  (let [n (.-length text)]
    (loop [i 0 depth 0 in-str false]
      (if (>= i n)
        (and (not in-str) (<= depth 0))
        (let [b (b-at text i)]
          (cond
            in-str (cond (= b 92) (recur (+ i 2) depth true)
                         (= b 34) (recur (inc i) depth false)
                         :else (recur (inc i) depth true))
            (= b 34) (recur (inc i) depth true)
            (= b 92) (recur (+ i 2) depth false)
            (= b 59) (let [j (loop [j i] (if (and (< j n) (not= 10 (b-at text j))) (recur (inc j)) j))]
                       (recur j depth false))
            (or (= b 40) (= b 91) (= b 123)) (recur (inc i) (inc depth) false)
            (or (= b 41) (= b 93) (= b 125)) (recur (inc i) (dec depth) false)
            :else (recur (inc i) depth false)))))))

(defn make-editor
  "a line editor. opts: :prompt (default \"> \"; may carry color escapes) · :prompt2 (the continuation prompt of a
   multi-line input; default spaces as wide as the prompt) · :complete (fn [prefix] candidates) · :complete?
   (fn [text] bool; default `balanced?`) · :history (a vector, oldest first) · :history-max (500) · :rows :cols
   (the size until the host reports one; 24 x 80)"
  [opts]
  (let [prompt (or (:prompt opts) "> ")]
    {:prompt prompt
     :prompt2 (or (:prompt2 opts) (apply str (repeat (display-width prompt) " ")))
     :complete (or (:complete opts) (fn [_] []))
     :complete? (or (:complete? opts) balanced?)
     :history (or (:history opts) [])
     :history-max (or (:history-max opts) 500)
     :rows (or (:rows opts) 24)
     :cols (or (:cols opts) 80)
     :pending ""
     :paste nil
     :kill ""
     :buf [] :pos 0 :hidx nil :saved [] :last-tab false
     :rend-cur 0 :rend-rows 0
     :dirty false
     :out []
     :done nil}))

(defn- join
  "byte strings joined unchanged (`str` would render a 0x01-led one as a symbol — vs/docs/abi.md, Bytes)"
  [coll]
  ;; one leaf of the total, each piece put once (a user namespace's `bytes` is core.clj's byte-array cast)
  (if (empty? coll)
    ""
    (let [out (__vs-rt-strleaf (reduce (fn [a p] (+ a (.-length p))) 0 coll))]
      (reduce (fn [at p] (__vs-rt-strput out at p)) 0 coll)
      (vs.core/rt-strleaf-done out))))

(defn text
  "the editor's current input as a string"
  [ed]
  (join (:buf ed)))

(defn- emit [ed s] (assoc ed :out (conj (:out ed) s)))

(defn out-str
  "the bytes the editor wants written, as one string"
  [ed]
  (join (:out ed)))

(defn- dirty [ed] (assoc ed :dirty true))

;; ── layout and redraw ───────────────────────────────────────────────────────────────────────────────────────────

(defn- advance
  "the terminal's cursor after writing a cell of width w at [row col] (col = cols is the pending-wrap state)"
  [row col w cols]
  (let [[row col] (if (>= col cols) [(inc row) 0] [row col])
        [row col] (if (> (+ col w) cols) [(inc row) 0] [row col])]
    [row (+ col w)]))

(defn- advance-str
  [row col s cols]
  (let [cps (split-cps s)]
    (loop [i 0 row row col col]
      (if (>= i (count cps))
        [row col]
        (let [cp (nth cps i)]
          (if (and (= cp esc) (< (inc i) (count cps)) (= "[" (nth cps (inc i))))
            (let [j (loop [j (+ i 2)]
                      (if (and (< j (count cps)) (in? (cp-value (nth cps j)) 0x20 0x3F)) (recur (inc j)) j))]
              (recur (inc j) row col))
            (let [[r c] (advance row col (cp-width cp) cols)] (recur (inc i) r c))))))))

(defn- norm [[row col] cols] (if (>= col cols) [(inc row) 0] [row col]))

(defn layout
  "where the prompt and the input put the terminal's cursor: {:cursor [row col] :end [row col] :text bytes} — rows
   counted from the prompt's row, the cursor normalized past a pending wrap; :text is what a redraw writes after
   the prompt's row is cleared"
  [ed]
  (let [cols (:cols ed) buf (:buf ed) n (count buf) p2 (:prompt2 ed)
        [r0 c0] (advance-str 0 0 (:prompt ed) cols)]
    (loop [i 0 row r0 col c0 out [(:prompt ed)] cur nil]
      (let [cur (if (and (nil? cur) (= i (:pos ed))) [row col] cur)]
        (if (>= i n)
          {:cursor (norm cur cols) :end [row col] :text (join out)}
          (let [cp (nth buf i)]
            (if (= cp "\n")
              (let [[r c] (advance-str (inc row) 0 p2 cols)]
                (recur (inc i) r c (conj (conj out "\r\n") p2) cur))
              (let [[r c] (advance row col (cp-width cp) cols)]
                (recur (inc i) r c (conj out (if (= cp "\t") " " cp)) cur)))))))))

(defn- csi [n letter] (if (> n 0) (str esc "[" n letter) ""))

(defn refresh
  "redraws the prompt and the input in place: back to the prompt's row, clear below, write it all, put the cursor
   back — one string, appended to :out"
  [ed]
  (let [{:keys [cursor end text]} (layout ed)
        cols (:cols ed)
        [er ec] end
        wrap-pad (>= ec cols)
        [er ec] (if wrap-pad [(inc er) 0] [er ec])
        [cr cc] cursor]
    (-> ed
        (emit (str (csi (:rend-cur ed) "A") "\r" esc "[J" text
                   (if wrap-pad "\r\n" "")
                   (csi (- er cr) "A") "\r" (csi cc "C")))
        (assoc :rend-cur cr :rend-rows (inc er) :dirty false))))

(defn- to-end
  "moves the terminal's cursor below the last row of the last redraw, at column 0"
  [ed]
  (-> ed
      (emit (str (csi (- (dec (:rend-rows ed)) (:rend-cur ed)) "B") "\r\n"))
      (assoc :rend-cur 0 :rend-rows 0)))

;; ── editing commands ────────────────────────────────────────────────────────────────────────────────────────────

(defn- set-buf [ed buf pos] (dirty (assoc ed :buf buf :pos pos :last-tab false)))

(defn insert
  "inserts the code points cps (a vector of strings) at the cursor"
  [ed cps]
  (let [{:keys [buf pos]} ed]
    (set-buf ed (into (into (subvec buf 0 pos) cps) (subvec buf pos)) (+ pos (count cps)))))

(defn- delete-range
  "removes [from, to) of the buffer; the cursor goes to from"
  [ed from to]
  (let [buf (:buf ed)]
    (set-buf ed (into (subvec buf 0 from) (subvec buf to)) from)))

(defn- kill-range
  [ed from to]
  (if (< from to)
    (assoc (delete-range ed from to) :kill (join (subvec (:buf ed) from to)))
    ed))

(defn- line-start [buf pos] (loop [i pos] (if (and (> i 0) (not= "\n" (nth buf (dec i)))) (recur (dec i)) i)))
(defn- line-end [buf pos] (loop [i pos] (if (and (< i (count buf)) (not= "\n" (nth buf i))) (recur (inc i)) i)))

(def delimiters #{" " "\t" "\n" "(" ")" "[" "]" "{" "}" "\"" ";" "," "'" "`" "~" "@" "^" "\\"})

(defn- space? [cp] (or (= cp " ") (= cp "\t") (= cp "\n")))
(defn- word-cp?
  "a letter or digit (any non-ASCII code point counts as a letter)"
  [cp]
  (let [c (cp-value cp)]
    (or (in? c 48 57) (in? c 65 90) (in? c 97 122) (>= c 0x80))))

(defn- word-left [buf pos]
  (let [i (loop [i pos] (if (and (> i 0) (not (word-cp? (nth buf (dec i))))) (recur (dec i)) i))]
    (loop [i i] (if (and (> i 0) (word-cp? (nth buf (dec i)))) (recur (dec i)) i))))

(defn- word-right [buf pos]
  (let [n (count buf)
        i (loop [i pos] (if (and (< i n) (not (word-cp? (nth buf i)))) (recur (inc i)) i))]
    (loop [i i] (if (and (< i n) (word-cp? (nth buf i))) (recur (inc i)) i))))

(defn- space-word-left [buf pos]
  (let [i (loop [i pos] (if (and (> i 0) (space? (nth buf (dec i)))) (recur (dec i)) i))]
    (loop [i i] (if (and (> i 0) (not (space? (nth buf (dec i))))) (recur (dec i)) i))))

(defn- move [ed pos] (dirty (assoc ed :pos pos :last-tab false)))

(defn- column-of [buf pos] (- pos (line-start buf pos)))

(defn- line-up
  "the cursor one line up within a multi-line input, the column kept as far as the line allows; nil on the first line"
  [ed]
  (let [{:keys [buf pos]} ed ls (line-start buf pos)]
    (when (> ls 0)
      (let [ps (line-start buf (dec ls)) col (column-of buf pos)]
        (move ed (if (< (+ ps col) (dec ls)) (+ ps col) (dec ls)))))))

(defn- line-down
  [ed]
  (let [{:keys [buf pos]} ed le (line-end buf pos)]
    (when (< le (count buf))
      (let [ns (inc le) ne (line-end buf ns) col (column-of buf pos)]
        (move ed (if (< (+ ns col) ne) (+ ns col) ne))))))

(defn- bell [ed] (emit ed (vs.core/byte 7)))

(defn- load-entry [ed hidx]
  (let [cps (if (nil? hidx) (:saved ed) (split-cps (nth (:history ed) hidx)))]
    (dirty (assoc ed :hidx hidx :buf cps :pos (count cps) :last-tab false))))

(defn history-prev
  [ed]
  (let [h (:history ed) hidx (:hidx ed)]
    (cond (= 0 (count h)) (bell ed)
          (nil? hidx) (load-entry (assoc ed :saved (:buf ed)) (dec (count h)))
          (> hidx 0) (load-entry ed (dec hidx))
          :else (bell ed))))

(defn history-next
  [ed]
  (let [h (:history ed) hidx (:hidx ed)]
    (cond (nil? hidx) (bell ed)
          (< hidx (dec (count h))) (load-entry ed (inc hidx))
          :else (load-entry ed nil))))

(defn- add-history
  [ed line]
  (let [h (:history ed)]
    (if (or (str/blank? line) (and (> (count h) 0) (= line (nth h (dec (count h))))))
      ed
      (let [h (conj h line)
            h (if (> (count h) (:history-max ed)) (subvec h (- (count h) (:history-max ed))) h)]
        (assoc ed :history h)))))

;; ── completion ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- common-prefix
  [a b]
  (let [n (if (< (.-length a) (.-length b)) (.-length a) (.-length b))]
    (loop [i 0] (if (and (< i n) (= (b-at a i) (b-at b i))) (recur (inc i)) (.slice a 0 i)))))

(defn- prefix-start [buf pos] (loop [i pos] (if (and (> i 0) (not (contains? delimiters (nth buf (dec i))))) (recur (dec i)) i)))

(defn- trim-right [s] (loop [n (.-length s)] (if (and (> n 0) (= 32 (b-at s (dec n)))) (recur (dec n)) (.slice s 0 n))))

(defn- list-candidates
  "writes the candidates below the input in columns, then a fresh prompt below them"
  [ed cands]
  (let [cols (:cols ed)
        w (+ 2 (reduce (fn [m c] (let [d (display-width c)] (if (> d m) d m))) 0 cands))
        per (let [k (quot cols w)] (if (< k 1) 1 k))
        rows (loop [cs cands out []]
               (if (empty? cs)
                 out
                 (recur (drop per cs)
                        (conj out (apply str (map (fn [c] (str c (apply str (repeat (- w (display-width c)) " "))))
                                                  (take per cs)))))))]
    (-> (to-end (if (:dirty ed) (refresh ed) ed))                ;; the input as typed stays above the list
        (emit (apply str (map (fn [r] (str (trim-right r) "\r\n")) rows)))
        (dirty))))

(defn complete-at-cursor
  "Tab: the prefix before the cursor through the :complete seam — one candidate replaces it, several replace it by
   their common prefix, and a second Tab that cannot extend it lists them"
  [ed]
  (let [{:keys [buf pos]} ed
        start (prefix-start buf pos)
        prefix (join (subvec buf start pos))
        cands (vec (sort (distinct ((:complete ed) prefix))))]
    (cond
      (= 0 (count cands)) (bell ed)
      (= 1 (count cands)) (let [ed (delete-range ed start pos)] (insert ed (split-cps (nth cands 0))))
      :else
      (let [lcp (reduce common-prefix cands)]
        (if (> (.-length lcp) (.-length prefix))
          (let [ed (delete-range ed start pos)] (assoc (insert ed (split-cps lcp)) :last-tab true))
          (if (:last-tab ed)
            (assoc (list-candidates ed cands) :last-tab false)
            (assoc (bell ed) :last-tab true)))))))

;; ── the dispatch ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- finish
  "ends the line: the cursor to the end of the input, the trailer (\"^C\") written there, then a new line —
   :done is [:line text], [:interrupt] or [:eof]"
  [ed done trailer]
  (-> (refresh (assoc ed :pos (count (:buf ed))))
      (emit (str trailer "\r\n" esc "[?2004l"))
      (assoc :rend-cur 0 :rend-rows 0 :done done)))

(defn- accept [ed]
  (let [t (text ed)]
    (if ((:complete? ed) t)
      (finish (add-history ed t) [:line t] "")
      (insert ed ["\n"]))))

(defn apply-key
  "one key -> the next editor value"
  [ed key]
  (let [{:keys [buf pos]} ed n (count buf)
        ed (if (= key :tab) ed (assoc ed :last-tab false))]
    (if (vector? key)
      (case (nth key 0)
        :char (insert ed [(nth key 1)])
        :resize (dirty (assoc ed :rows (nth key 1) :cols (nth key 2)))
        ed)
      (case key
        :enter (accept ed)
        :M-enter (insert ed ["\n"])
        :C-c (finish ed [:interrupt] "^C")
        :C-d (if (= 0 n) (finish ed [:eof] "") (if (< pos n) (delete-range ed pos (inc pos)) ed))
        :delete (if (< pos n) (delete-range ed pos (inc pos)) ed)
        :backspace (if (> pos 0) (delete-range ed (dec pos) pos) ed)
        (:left :C-b) (if (> pos 0) (move ed (dec pos)) ed)
        (:right :C-f) (if (< pos n) (move ed (inc pos)) ed)
        (:home :C-a) (move ed (line-start buf pos))
        (:end :C-e) (move ed (line-end buf pos))
        (:M-b :C-left :M-left) (move ed (word-left buf pos))
        (:M-f :C-right :M-right) (move ed (word-right buf pos))
        :up (or (line-up ed) (history-prev ed))
        :down (or (line-down ed) (history-next ed))
        :C-p (history-prev ed)
        :C-n (history-next ed)
        :C-k (let [le (line-end buf pos)] (kill-range ed pos (if (and (= le pos) (< pos n)) (inc pos) le)))
        :C-u (kill-range ed (line-start buf pos) pos)
        :C-w (kill-range ed (space-word-left buf pos) pos)
        :M-backspace (kill-range ed (word-left buf pos) pos)
        :M-d (kill-range ed pos (word-right buf pos))
        :C-y (if (> (count (:kill ed)) 0) (insert ed (split-cps (:kill ed))) ed)
        :C-t (cond (or (< n 2) (= pos 0)) ed
                   (= pos n) (set-buf ed (into (subvec buf 0 (- n 2)) [(nth buf (dec n)) (nth buf (- n 2))]) n)
                   :else (set-buf ed (into (into (subvec buf 0 (dec pos)) [(nth buf pos) (nth buf (dec pos))])
                                           (subvec buf (inc pos)))
                                  (inc pos)))
        :C-l (dirty (assoc (emit ed (str esc "[H" esc "[2J")) :rend-cur 0 :rend-rows 0))
        :tab (complete-at-cursor ed)
        :paste-start (assoc ed :paste "")
        ed))))

(defn feed
  "the editor after the byte string `chunk` (appended to bytes an earlier chunk left undecoded): every key applied in
   order until the line ends; the bytes after its end stay in :pending for the next line; one redraw at the end"
  [ed chunk]
  (let [s (vs.core/rt-bytes (:pending ed) chunk)   ; the language's byte join
        n (.-length s)]
    (loop [ed (assoc ed :pending "") i 0]
      (cond
        (some? (:done ed)) (assoc ed :pending (.slice s i))
        (>= i n) (if (:dirty ed) (refresh ed) ed)
        (some? (:paste ed))
        (let [j (find-sub s paste-end i)]
          (if (>= j 0)
            (recur (assoc (insert ed (split-cps (paste-text (vs.core/rt-bytes (:paste ed) (.slice s i j))))) :paste nil) (+ j 6))
            (let [keep (loop [k (if (> (- n 5) i) (- n 5) i)] (cond (>= k n) n (= 27 (b-at s k)) k :else (recur (inc k))))]
              (recur (assoc ed :paste (vs.core/rt-bytes (:paste ed) (.slice s i keep)) :pending (.slice s keep)) n))))
        :else
        (let [r (next-key s i)]
          (if (nil? r)
            (let [ed (assoc ed :pending (.slice s i))] (if (:dirty ed) (refresh ed) ed))
            (recur (apply-key ed (nth r 0)) (nth r 1))))))))

(defn begin-line
  "a fresh line: the per-line state reset, bracketed paste on, the prompt drawn, then any typeahead decoded"
  [ed]
  (-> ed
      (assoc :buf [] :pos 0 :hidx nil :saved [] :last-tab false :done nil :out [] :paste nil
             :rend-cur 0 :rend-rows 0)
      (emit (str esc "[?2004h"))
      (refresh)
      (feed "")))

(defn read-line!
  "edits one line through io {:read (fn [] chunk-or-nil) :write (fn [s])} -> [editor kind text]: kind :line with the
   line's text, :interrupt (C-c: the line was cancelled) or :eof (C-d on an empty line, or the end of input), text nil
   for both. The kind is separate from the text because a typed line can BE a keyword: a string that starts with `:`
   is one in VS (`(= \":eof\" :eof)` is true), so a line `:eof` must never be read as the end of input."
  [ed io]
  (loop [ed (begin-line ed)]
    ((:write io) (out-str ed))
    (let [ed (assoc ed :out [])]
      (if-let [d (:done ed)]
        [ed (nth d 0) (if (= 2 (count d)) (nth d 1) nil)]
        (let [chunk ((:read io))]
          (if (nil? chunk)
            (let [ed (finish ed [:eof] "")]
              ((:write io) (out-str ed))
              [(assoc ed :out []) :eof nil])
            (recur (feed ed chunk))))))))
