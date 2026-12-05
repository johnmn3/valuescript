(ns veil.term-editor-test
  "veil.term-editor, headless: terminal bytes -> keys -> veil.input -> one swap! of the editor atom each -> a save
   on every swap! that changes the text (through a recording writer, never a file), undo over every kind of edit,
   a bracketed paste, keys split across chunks, the session's own keys, and the frame drawn at the end."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [veil.text :as t]
            [veil.text-render :as tr]
            [veil.term-editor :as te]))

(def esc (vs.core/byte 27))
(def DEL (vs.core/byte 127))
(def C-q (vs.core/byte 17))
(def C-s (vs.core/byte 19))
(def C-y (vs.core/byte 25))
(def C-z (vs.core/byte 26))

(defn harness
  "an editor over text titled f.txt, a writer that records instead of writing, and a session (6 x 30 unless opts
   say otherwise) -> {:editor :saves :written :session}"
  [text opts]
  (let [rows (or (:rows opts) 6)
        editor (atom (te/editor-for text "f.txt" rows))
        saves (atom {:count 0 :ok true :message nil})
        written (atom [])
        save-fn (te/saver (fn [p s] (swap! written conj [p s])) "f.txt" (te/line-break text) saves)]
    (te/watch-saves! editor save-fn)
    {:editor editor :saves saves :written written
     :session (te/session-for editor save-fn "f.txt"
                              {:rows rows :cols (or (:cols opts) 30) :draw? (:draw? opts)
                               :memory-stop (:memory-stop opts) :memory-quit (:memory-quit opts)})}))

(defn drive
  "runs the session over the byte chunks, then the end of input -> the harness with the final :session and :out
   (every byte written)"
  [h chunks]
  (let [left (atom chunks)
        out (atom [])
        io {:read (fn [] (let [c (first @left)] (swap! left rest) c))
            :write (fn [s] (swap! out conj s))}
        s (te/run! (:editor h) (:saves h) (:session h) io)]
    (assoc h :session s :out (apply vs.core/bytes "" @out))))

(defn text [h] (te/text-of @(:editor h)))
(defn last-written [h] (second (peek @(:written h))))
(defn cursor [h] (tr/cursor-offset (:view @(:editor h))))
(defn cursor-line [h] (tr/line-number (te/doc-of @(:editor h)) (cursor h)))

(defn numbered [n]
  (loop [i 1 out []]
    (if (> i n)
      (apply vs.core/bytes out)
      (recur (inc i) (conj out (if (= i 1) "" "\n") "line " (str i))))))

;; ── keys into the atom, saves out of the watch ─────────────────────

(deftest every-text-change-is-saved
  (let [h (drive (harness "hello" {}) ["X" "Y"])]
    (is (= "XYhello" (text h)))
    (is (= [["f.txt" "Xhello"] ["f.txt" "XYhello"]] @(:written h)) "one save per swap! that changed the text")
    (is (= 2 (:count @(:saves h))))
    (is (:quit (:session h)) "the end of input ends the session")))

(deftest moving-saves-nothing
  (let [h (drive (harness "ab\ncd" {}) [(vs.core/bytes esc "[B") (vs.core/bytes esc "[C") (vs.core/bytes esc "[F")])]
    (is (= 5 (cursor h)) "down, right, End: the end of line 2")
    (is (= [] @(:written h)))))

(deftest the-resurrect-lane-keys
  ;; the prior work's headless proof (docs/code-editor/resurrect-status.md §4), now as terminal bytes
  (let [h (drive (harness "(ns demo)\n(defn greet [n]\n  (str \"hi \" n))\n" {})
                 ["X" "Y" (vs.core/bytes esc "[B") (vs.core/bytes esc "[F") "!" "\r" "z" DEL "w"])]
    (is (= "XY(ns demo)\n(defn greet [n]!\nw\n  (str \"hi \" n))\n" (text h)))
    (is (= (text h) (last-written h)))
    (is (= 7 (count @(:written h))) "X Y ! Enter z Backspace w: seven text changes, seven saves")))

(deftest typing-utf8
  (let [h (drive (harness "x" {}) ["é" "😀"])]
    (is (= "é😀x" (text h)) "a character of several bytes goes in as text input")
    (is (= 6 (cursor h)))))

(deftest backspace-and-delete-by-character
  (let [h (drive (harness "aé😀b" {}) [(vs.core/bytes esc "[F") DEL (vs.core/bytes esc "[D" esc "[D") (vs.core/bytes esc "[3~")])]
    (is (= "a😀" (text h)) "End, Backspace (b), Left Left (over 😀, then é), Delete (é)")))

(deftest an-edn-file
  ;; the runtime carries a :-led string as a keyword (vs/test/veil/keyword_text_test.vs)
  (let [h (drive (harness ":a 1\n:b 2" {}) [(vs.core/bytes esc "[F") " ;x"])]
    (is (= ":a 1 ;x\n:b 2" (last-written h)))))

(deftest crlf-is-kept
  (let [h (drive (harness "a\r\nb" {}) ["X"])]
    (is (= "Xa\nb" (text h)))
    (is (= "Xa\r\nb" (last-written h)) "the file keeps the line break it had")))

;; ── undo ───────────────────────────────────────────────────────────

(deftest undo-and-redo-see-every-edit
  (let [edits ["a" "b" DEL "\r"]
        undone (drive (harness "x" {}) (conj edits C-z C-z C-z C-z))
        redone (drive (harness "x" {}) (conj edits C-z C-z C-z C-z C-y C-y C-y C-y))]
    (is (= "x" (text undone)) "typing, Backspace and Enter all undone")
    (is (= "x" (last-written undone)) "and the undo saved")
    (is (= "a\nx" (text redone)))
    (is (= "a\nx" (last-written redone)))))

(deftest nothing-to-undo
  (let [h (drive (harness "x" {}) [C-z C-y])]
    (is (= "x" (text h)))
    (is (= [] @(:written h)))))

;; ── pastes and split keys ──────────────────────────────────────────

(deftest a-bracketed-paste-is-one-insertion
  (let [h (drive (harness "" {}) [(vs.core/bytes esc "[200~" "one\r\ntwo\rthree" (vs.core/byte 7) esc "[201~")])]
    (is (= "one\ntwo\nthree" (text h)) "CR LF and CR are line breaks, other control bytes dropped")
    (is (= 1 (count @(:written h))))))

(deftest a-paste-split-across-chunks
  (let [h (drive (harness "" {}) [(vs.core/bytes esc "[200~" "on") (vs.core/bytes "e" esc "[20") (vs.core/bytes "1~" "!")])]
    (is (= "one!" (text h)))))

(deftest a-key-split-across-chunks
  (let [h (drive (harness "ab\ncd" {}) [esc "[" "B" "X"])]
    (is (= "ab\nXcd" (text h)))))

(deftest pasted-text
  (is (= "a\nb\nc\td" (te/paste-text (vs.core/bytes "a\r\nb\rc\td" (vs.core/byte 1)))))
  (is (= "" (te/paste-text ""))))

;; ── the session's own keys ─────────────────────────────────────────

(deftest c-q-quits
  (let [h (drive (harness "x" {}) [(vs.core/bytes "a" C-q "b") "c"])]
    (is (= "ax" (text h)) "nothing after C-q is read")
    (is (:quit (:session h))))
  (let [h (drive (harness "x" {}) [(vs.core/bytes "a" (vs.core/byte 24) "b")])]
    (is (= "ax" (text h)) "C-x quits too")))

(deftest c-s-saves-now
  (let [h (drive (harness "x" {}) [C-s])]
    (is (= [["f.txt" "x"]] @(:written h)) "saved although nothing changed")
    (is (= "saved 1 byte" (:message (:session h))))))

(deftest paging
  (let [h (drive (harness (numbered 30) {:rows 6}) [(vs.core/bytes esc "[6~")])]
    (is (= 5 (cursor-line h)) "six rows: five of text, a page of four lines")
    (let [h2 (drive (harness (numbered 30) {:rows 6}) [(vs.core/bytes esc "[6~" esc "[6~" esc "[5~")])]
      (is (= 5 (cursor-line h2))))))

;; ── drawing ────────────────────────────────────────────────────────

(deftest drawing
  (let [h (drive (harness "hello" {:draw? true :rows 4 :cols 40}) ["X"])
        f (:frame (:session h))]
    (is (str/includes? (:out h) (vs.core/bytes esc "[2J")) "the first frame paints the whole screen")
    (is (= "  1 Xhello" (subs (tr/row-text f 0) 0 10)))
    (is (str/includes? (tr/row-text f 3) "saved 6 bytes") "the status line reports the save")
    (is (str/includes? (tr/row-text f 3) "Ln 1, Col 2"))
    (is (= [0 5] (:cursor f)))))

(deftest a-resize
  (let [h (drive (harness "hello" {:draw? true :rows 4 :cols 30}) [(vs.core/bytes esc "[8;10;40t")])
        f (:frame (:session h))]
    (is (= [10 40] (:size f)))
    (is (= 10 (count (:rows f))))))

;; ── a file taller than the screen, to the bottom and back ──────────

(def PGDN (vs.core/bytes esc "[6~"))
(def PGUP (vs.core/bytes esc "[5~"))
(def DOWN (vs.core/bytes esc "[B"))
(def UP (vs.core/bytes esc "[A"))

(defn source-line [i] (vs.core/bytes "(defn f" (str i) " [x] (+ x " (str i) ")) ; a line of a source file, number " (str i)))

(defn source-file
  "n lines like a source file's, some sixty characters each"
  [n]
  (loop [i 1 out []]
    (if (> i n) (apply vs.core/bytes out) (recur (inc i) (conj out (if (= i 1) "" "\n") (source-line i))))))

(defn keys-of
  "the key k, n times, each a read of its own — and so a frame of its own, as a terminal delivers a held key"
  [k n]
  (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out k)) out)))

(defn shows?
  "does row r of the session's last frame show line ln of source-file (a 200-line file: a gutter of 3 digits)?"
  [h r ln]
  (let [s (str ln)]
    (str/starts-with? (tr/row-text (:frame (:session h)) r)
                      (vs.core/bytes (subs "   " 0 (- 3 (count s))) s " " (source-line ln)))))

(deftest scrolling-a-tall-file-to-the-bottom-and-back
  ;; vs edit trapped (wasm `unreachable`) paging or arrowing through a file taller than the screen: each key drew its
  ;; frame from per-character cells and found the cursor's line by a scan from line 1, and a compiled program never
  ;; frees what it builds, so arrowing a 200-line source file down and back filled the 2 GiB slab ("out of memory: no
  ;; memory left in the slab, building a vector"). Every key here draws, as on a terminal: 24 x 80, 23 rows of text.
  (let [file (source-file 200)
        run (fn [chunks] (drive (harness file {:draw? true :rows 24 :cols 80}) chunks))]
    (let [h (run (keys-of PGDN 12))]
      (is (= 200 (cursor-line h)) "paged to the last line")
      (is (shows? h 0 200) "a page down past the end leaves the last line on top")
      (is (str/includes? (tr/row-text (:frame (:session h)) 23) "Ln 200, Col 1")))
    (let [h (run (into (keys-of PGDN 12) (keys-of PGUP 12)))]
      (is (= 1 (cursor-line h)) "and paged back to the first")
      (is (and (shows? h 0 1) (shows? h 22 23)) "lines 1 to 23 on the screen"))
    (let [h (run (keys-of DOWN 210))]
      (is (= 200 (cursor-line h)) "arrowed to the last line")
      (is (and (shows? h 0 178) (shows? h 22 200)) "the screen follows: lines 178 to 200")
      (is (= [22 4] (:cursor (:frame (:session h)))) "the cursor on the last text row, after the gutter"))
    (let [p0 (vs.core/rt-memory-pages)
          h (run (into (keys-of DOWN 210) (keys-of UP 210)))
          grown (- (vs.core/rt-memory-pages) p0)]
      (is (= 1 (cursor-line h)) "and arrowed back to the first")
      (is (and (shows? h 0 1) (shows? h 22 23)) "lines 1 to 23 again")
      (is (= [0 4] (:cursor (:frame (:session h)))))
      (is (< grown 4096) (vs.core/bytes "420 keys, each drawn, grew the slab " (str grown) " pages of 64 KiB — under an eighth of"
                                " its 32,768; before the fix each cost megabytes and the round trip did not fit")))))

(deftest near-the-slab-ceiling-keys-are-refused-not-trapped
  ;; a compiled program never frees, so a long enough session nears the slab's ceiling: within :memory-stop pages of
  ;; it the session refuses keys that edit or move (every edit is saved already) and within :memory-quit it ends as
  ;; C-q does — a key never meets the trap. Here the thresholds are past any slab, so every key is near the end.
  (let [h (drive (harness "abc" {:memory-stop 99999}) ["X" DOWN])]
    (is (= "abc" (text h)) "typing and moving refused")
    (is (= [] @(:written h)))
    (is (= te/memory-full (:message (:session h))) "the status line says why")
    (is (not (:memory-full (:session h))) "refused, not ended: the input's end ended it"))
  (let [h (drive (harness "abc" {:memory-stop 99999}) ["X" C-s])]
    (is (= [["f.txt" "abc"]] @(:written h)) "C-s still saves")
    (is (= "saved 3 bytes" (:message (:session h)))))
  (let [h (drive (harness "abc" {:memory-quit 99999}) ["X" "Y"])]
    (is (= "abc" (text h)))
    (is (:quit (:session h)) "the session ended itself")
    (is (:memory-full (:session h)))))

;; ── pieces ─────────────────────────────────────────────────────────

(deftest the-change-an-edit-made
  (is (= {:from 1 :to 2 :insert ""} (te/edit-spec "abc" "ac")))
  (is (= {:from 1 :to 1 :insert "\n"} (te/edit-spec "ab" "a\nb")))
  (is (= {:from 2 :to 2 :insert "b"} (te/edit-spec "ab" "abb")))
  (is (= {:from 0 :to 0 :insert ""} (te/edit-spec "" ""))))

(deftest line-breaks
  (is (= "\r\n" (te/line-break "a\r\nb")))
  (is (= "\n" (te/line-break "a\nb\r\n")) "the first line decides")
  (is (= "\n" (te/line-break "abc"))))
