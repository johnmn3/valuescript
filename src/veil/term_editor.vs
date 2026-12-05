(ns veil.term-editor
  "Veil on a terminal — the editing session behind `vs edit`. The editor is veil.peer-editor's value in an atom
   (slab-resident, as every VS atom); the terminal layer's bytes (vs.term.io) are decoded into keys by
   vs.term.lineedit/next-key, each key goes through veil.input into one swap! of that atom, a watch saves the
   file on every swap! that changes its text, and veil.text-render draws the result. The same compiled program
   runs on every host: the wasmtime and Node hosts' terminal, and xterm.js in the browser host.

   Keys (veil's default keymap for the editing keys):
     printable text, UTF-8 · Enter · Tab (two spaces) · Backspace · Delete, C-d · arrows, C-b C-f C-p C-n ·
     Home End, C-a C-e · PageUp PageDown · bracketed paste (one insertion)
     C-z (C-_) undo · C-y redo · C-s save now · C-l redraw · C-q (C-x) quit · C-c shows how to quit
   Every text change is saved as it happens, so C-q never loses an edit and C-s only confirms.

   Every text change is recorded in the editor's history (veil.commands) as an undo step of its own: a keymap
   command that edits (Backspace, Delete, Enter answer a view) is dispatched as the one change it made. Steps are
   never grouped, because grouping composes changes and veil.changeset/compose drops text (measured:
   docs/code-editor/edit-status.md, follow-ups).

   Off a terminal (vs.term.io/mode not :raw) nothing is drawn: stdin's bytes are the keys, decoded and saved the
   same way, so `vs edit f < keys` is a script of keystrokes. A line ends the session's report in every mode.

   A user namespace: text and keys are read by byte through the host methods (.-length, .slice, .charCodeAt), and
   the join is `vs.core/bytes` (core.clj's `bytes` is a byte-array cast)."
  (:require [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.view :as v]
            [veil.commands :as cmd]
            [veil.input :as inp]
            [veil.peer-editor :as pe]
            [veil.text-render :as tr]
            [vs.term.io :as io]
            [vs.term.lineedit :as le]))

(def hint "C-q quit · C-s save · C-z undo · C-y redo")

;; ── the editor value ───────────────────────────────────────────────

(defn doc-of [ed] (:doc (:state (:view ed))))
(defn text-of [ed] (pe/editor-text ed))

(defn editor-for
  "veil.peer-editor's editor for text, titled path, its view measured for a screen of `rows` rows"
  [text path rows]
  (let [ed (pe/create-editor text path)]
    (assoc ed :view (tr/terminal-view (:view ed) (dec rows)))))

(defn line-break
  "the line break the text uses: \"\\r\\n\" when its first line ends with one, else \"\\n\""
  [text]
  (let [n (.-length text)]
    (loop [i 0]
      (cond (>= i n) "\n"
            (= 10 (.charCodeAt text i)) (if (and (> i 0) (= 13 (.charCodeAt text (dec i)))) "\r\n" "\n")
            :else (recur (inc i))))))

(defn edit-spec
  "the one change that turns text a into text b: their common prefix and suffix kept, the middle replaced"
  [a b]
  (let [n (.-length a) m (.-length b) k (min n m)
        p (loop [i 0]
            (if (and (< i k) (= (.charCodeAt a i) (.charCodeAt b i))) (recur (inc i)) i))
        q (loop [j 0]
            (if (and (< j (- k p)) (= (.charCodeAt a (- n j 1)) (.charCodeAt b (- m j 1)))) (recur (inc j)) j))]
    {:from p :to (- n q) :insert (.slice b p (- m q))}))

(def undo-step-ms
  "the time recorded between two changes: past veil.commands' 500 ms grouping, so each change is an undo step of
   its own and the history never composes two of them"
  1000)

(defn dispatch
  "the editor after a change spec, the change recorded in its history as one undo step — veil.peer-editor's
   editor-dispatch without the grouping"
  [ed spec]
  (let [view (:view ed)
        state (:state view)
        changes (:changes (st/update-state state spec))
        hist (:history ed)]
    (assoc ed
           :view (v/view-dispatch view spec)
           :history (cmd/history-push hist changes (cs/invert changes (:doc state))
                                      (+ (:last-timestamp hist) undo-step-ms))
           :dirty true)))

(defn apply-result
  "the editor after veil.input answered r for a key: nil (nothing to do: Backspace at the start), a view (a keymap
   command) or a change spec. A command that moved only the cursor keeps its view; one that edited is dispatched
   as the change it made, so the history sees every edit."
  [ed r]
  (cond
    (nil? r) ed
    (= :editor-view (:type r))
    (if (identical? (doc-of ed) (:doc (:state r)))
      (assoc ed :view r)
      (let [ed2 (dispatch ed (edit-spec (text-of ed) (t/text->string (:doc (:state r)))))
            view (:view ed2)]
        (assoc ed2 :view (assoc view :state (assoc (:state view) :selection (:selection (:state r)))))))
    :else (dispatch ed r)))

(defn press
  "the editor after a veil.input key event (the keymap first, then character input)"
  [ed ev]
  (let [hr (inp/process-key-event (:view ed) [(:keymap (:config ed))] ev)]   ;; [handled r], read by nth
    (if (nth hr 0) (apply-result ed (nth hr 1)) ed)))

(defn type-text
  "the editor after typed text: a key event when veil.input takes it as one (one byte), else text input (a
   character of several UTF-8 bytes)"
  [ed s]
  (let [hr (inp/process-key-event (:view ed) [(:keymap (:config ed))] {:key s})]   ;; [handled r]
    (apply-result ed (if (nth hr 0) (nth hr 1) (inp/text-input->spec (:state (:view ed)) s)))))

(defn undo
  "the editor with its last change undone"
  [ed]
  (let [r (cmd/history-undo (:history ed))]
    (if r
      (let [[h inverse] r]
        (assoc ed :view (v/view-dispatch (:view ed) {:changes inverse}) :history h :dirty true))
      ed)))

(defn redo
  "the editor with the last undone change done again"
  [ed]
  (let [r (cmd/history-redo (:history ed))]
    (if r
      (let [[h changes] r]
        (assoc ed :view (v/view-dispatch (:view ed) {:changes changes}) :history h :dirty true))
      ed)))

(defn page
  "the editor with its cursor and its screen moved n lines (down when positive), the character column kept"
  [ed n]
  (let [view (:view ed)
        doc (doc-of ed)
        lines (t/text-lines doc)
        head (tr/cursor-offset view)
        ln (tr/line-number doc head)
        col (t/char-column (t/line-text doc ln) (- head (t/line-start doc ln)))
        target (max 1 (min lines (+ ln n)))
        pos (+ (t/line-start doc target) (t/column-offset (t/line-text doc target) col))
        top (max 0 (min (dec lines) (+ (:scroll-top view) n)))]
    (assoc ed :view (v/view-scroll (v/view-dispatch view {:selection (sel/cursor pos)}) top))))

;; ── keys ───────────────────────────────────────────────────────────

(def key-events
  "terminal keys (vs.term.lineedit/next-key) as veil.input key events"
  {:left {:key "ArrowLeft"} :right {:key "ArrowRight"} :up {:key "ArrowUp"} :down {:key "ArrowDown"}
   :C-b {:key "ArrowLeft"} :C-f {:key "ArrowRight"} :C-p {:key "ArrowUp"} :C-n {:key "ArrowDown"}
   :home {:key "Home"} :end {:key "End"} :C-a {:key "Home"} :C-e {:key "End"}
   :backspace {:key "Backspace"} :delete {:key "Delete"} :C-d {:key "Delete"}
   :enter {:key "Enter"} :M-enter {:key "Enter"} :tab {:key "Tab"}})

(defn paste-text
  "pasted bytes as the text to insert: CR LF and a lone CR become a line break, control bytes but tab and line
   feed are dropped"
  [s]
  (let [n (.-length s)]
    (loop [i 0 start 0 out []]
      (if (>= i n)
        (apply vs.core/bytes "" (conj out (.slice s start n)))
        (let [b (.charCodeAt s i)]
          (cond
            (or (>= b 32) (= b 9) (= b 10)) (recur (inc i) start out)
            (= b 13) (let [j (if (and (< (inc i) n) (= 10 (.charCodeAt s (inc i)))) (+ i 2) (inc i))]
                       (recur j j (conj out (.slice s start i) "\n")))
            :else (recur (inc i) (inc i) (conj out (.slice s start i)))))))))

(defn- page-rows [session] (max 1 (- (:rows session) 2)))

(defn edit-key
  "the editor after one key that edits or moves (every key but the session's own)"
  [ed key session]
  (let [kind (when (vector? key) (nth key 0))]
    (cond
      (= kind :char) (type-text ed (nth key 1))
      (= kind :paste) (apply-result ed (inp/paste->spec (:state (:view ed)) (paste-text (nth key 1))))
      (or (= key :C-z) (= key :C-_)) (undo ed)
      (= key :C-y) (redo ed)
      (= key :page-up) (page ed (- (page-rows session)))
      (= key :page-down) (page ed (page-rows session))
      :else (let [ev (get key-events key)] (if ev (press ed ev) ed)))))

(defn- failed? [r] (or (vs.core/rt-thrown? r) (vs.core/rt-trip? r)))

;; ── the slab's ceiling ─────────────────────────────────────────────
;; A compiled program never frees what it builds (vs/docs/architecture.md, Memory): every key leaves its garbage in
;; the slab, and the slab stops at 2 GiB, where the next allocation traps the module. So the session watches what is
;; left: near the end it takes no key that edits or moves, at the end it leaves as C-q does — a key never meets the trap.

(def memory-ceiling "the slab's last page (64 KiB pages; 2 GiB)" 32768)
(def default-memory-stop "pages left at which a key that edits or moves is refused (128 MiB)" 2048)
(def default-memory-quit "pages left at which the session ends itself (16 MiB)" 256)
(def memory-full "memory nearly full: every edit is saved; C-q, then reopen the file to go on")

(defn- session-key?
  "is key one of the session's own (quit, save, redraw, the C-c hint, a resize)?"
  [key]
  (or (= key :C-q) (= key :C-x) (= key :C-s) (= key :C-l) (= key :C-c) (and (vector? key) (= :resize (nth key 0)))))

(declare handle-key*)

(defn handle-key!
  "one key: the session's own keys change the session — C-q or C-x quit, C-s save now, C-l redraw, C-c a hint, a resize
   — and every other key is one swap! of the editor. A key that throws or trips leaves the editor as it was and
   says so on the status line. Within the session's :memory-stop pages of the slab's ceiling a key that edits or moves
   is refused, and within :memory-quit the session ends (:quit and :memory-full). Answers the session."
  [editor session key]
  (let [left (- memory-ceiling (vs.core/rt-memory-pages))]
    (cond
      (<= left (:memory-quit session)) (assoc session :quit true :memory-full true :message memory-full)
      (and (<= left (:memory-stop session)) (not (session-key? key))) (assoc session :message memory-full)
      :else (handle-key* editor session key))))

(defn- handle-key*
  [editor session key]
  (let [kind (when (vector? key) (nth key 0))
        r (vs.core/rt-try-any
            (fn []
              (cond
                (or (= key :C-q) (= key :C-x)) (assoc session :quit true)
                (= key :C-s) (assoc session :message ((:save-now session) @editor))
                (= key :C-l) (assoc session :frame nil)
                (= key :C-c) (assoc session :message "C-q quits; every edit is already saved")
                (= kind :resize) (let [rows (nth key 1)]
                                   (swap! editor (fn [ed] (assoc ed :view (tr/terminal-view (:view ed) (dec rows)))))
                                   (assoc session :rows rows :cols (nth key 2)))
                :else (do (swap! editor (fn [ed] (edit-key ed key session)))
                          session))))]
    (if (failed? r)
      (assoc session :message (vs.core/bytes "that key failed: " (pr-str (vs.core/rt-thrown-value r))))
      r)))

(defn- find-bytes
  "the index of pat in s at or after from, -1 when absent (a slice is taken only where pat's first byte is)"
  [s pat from]
  (let [n (.-length s) m (.-length pat) b0 (.charCodeAt pat 0)]
    (loop [i from]
      (cond (> (+ i m) n) -1
            (and (= b0 (.charCodeAt s i)) (= pat (.slice s i (+ i m)))) i
            :else (recur (inc i))))))

(defn feed!
  "every key in the bytes s, in order (a bracketed paste is one key); the bytes of a key not yet complete wait in
   :pending for the next chunk. Stops at C-q. Answers the session."
  [editor session s]
  (let [n (.-length s)]
    (loop [session (assoc session :message nil :pending "") i 0]
      (if (or (:quit session) (>= i n))
        session
        (let [k (le/next-key s i)]
          (if (nil? k)
            (assoc session :pending (.slice s i))
            (let [key (nth k 0) j (nth k 1)]   ;; by nth: a destructuring binding builds a seq on every key
              (if (= key :paste-start)
                (let [e (find-bytes s le/paste-end j)]
                  (if (< e 0)
                    (assoc session :pending (.slice s i))
                    (recur (handle-key! editor session [:paste (.slice s j e)]) (+ e (.-length le/paste-end)))))
                (recur (handle-key! editor session key) j)))))))))

;; ── saving ─────────────────────────────────────────────────────────

(defn save!
  "writes the editor's text to path through (write path text), its line breaks as sep -> [ok? message]"
  [write path sep ed]
  (let [text (t/text->string (doc-of ed) sep)
        r (vs.core/rt-try-any (fn [] (write path text)))]
    (if (failed? r)
      [false (vs.core/bytes "NOT SAVED: " path " cannot be written")]
      [true (vs.core/bytes "saved " (str (.-length text)) (if (= 1 (.-length text)) " byte" " bytes"))])))

(defn saver
  "a save: (fn [ed] message) writing ed's text through (write path text), the outcome kept in the atom `saves`
   ({:count :ok :message})"
  [write path sep saves]
  (fn [ed]
    (let [[ok msg] (save! write path sep ed)]
      (swap! saves (fn [s] {:count (inc (:count s)) :ok ok :message msg}))
      msg)))

(defn watch-saves!
  "saves through save-fn on every swap! of `editor` that changes its text. The watch captures save-fn alone: on
   this runtime a closure of four arguments and four captures whose inner closure re-captures those four throws an
   arity error (docs/code-editor/edit-status.md §4)"
  [editor save-fn]
  (add-watch editor :save
             (fn [_k _r was now]
               (when (not (identical? (doc-of was) (doc-of now)))
                 (save-fn now)))))

;; ── the session ────────────────────────────────────────────────────

(defn session-for
  "a session for `editor`, titled path, C-s saving through save-fn: {:rows :cols :title :tab-width :draw? ...}"
  [editor save-fn path {:keys [rows cols draw? message memory-stop memory-quit]}]
  (let [tab-width (or (:tab-size (:config @editor)) 4)]
    {:rows rows :cols cols :title path :draw? draw? :pending "" :frame nil :quit false
     :message message
     :tab-width tab-width
     :render-opts {:title path :tab-width tab-width}
     :memory-stop (or memory-stop default-memory-stop)
     :memory-quit (or memory-quit default-memory-quit)
     :save-now save-fn}))

(defn- status-message [session saves]
  (or (:message session) (:message saves) hint))

(defn render!
  "draws the editor: its view scrolled to the cursor (a swap! that changes no text, made only when the view moves),
   the frame — the last frame's rows reused where they draw the same — and the rows that changed since the last
   frame, in one write. Answers the session with its new frame. Every key draws, and a compiled program never frees
   what a draw builds (vs/docs/architecture.md, Memory), so a draw builds only what changed."
  [editor saves session io]
  (let [rows (:rows session) cols (:cols session)
        opts (:render-opts session)
        ed @editor
        view (tr/follow (:view ed) rows cols opts)
        ed (if (identical? view (:view ed)) ed (swap! editor (fn [e] (assoc e :view view))))
        f (tr/frame (:view ed) rows cols (assoc opts :message (status-message session @saves) :prev (:frame session)))
        out (tr/repaint (:frame session) f)]
    (when (> (.-length out) 0) ((:write io) out))
    (assoc session :frame f)))

(defn run!
  "the session over io {:read (fn [] chunk-or-nil) :write (fn [bytes])}: each chunk read is fed key by key, and
   drawn when the session draws, until C-q or the end of input. Answers the session."
  [editor saves session io]
  (loop [session (if (:draw? session) (render! editor saves session io) session)]
    (if (:quit session)
      session
      (let [chunk ((:read io))]
        (if (nil? chunk)
          (assoc session :quit true)
          (let [session (feed! editor session (vs.core/bytes (:pending session) chunk))]
            (recur (if (:draw? session) (render! editor saves session io) session))))))))

(defn open
  "the editor for the file at path, measured for `rows` rows: {:editor :sep :new?} — a file that cannot be read
   is a new, empty one"
  [path rows]
  (let [r (vs.core/rt-try-any (fn [] (slurp path)))
        new? (failed? r)
        text (if new? "" r)]
    {:editor (editor-for text path rows) :sep (line-break text) :new? new?}))

(defn main
  "`vs edit`'s program: edits the file named by the first of args, saving through spit. On a terminal the editor
   draws itself on the alternate screen until C-q or the end of input; anywhere else stdin's bytes are the keys and
   nothing is drawn. Then one line: the file, its size, the saves."
  [args]
  (let [path (first args)]
    (if (nil? path)
      (do (io/write! "usage: vs edit <file>\n") (System/exit 2))
      (let [draw? (= :raw (io/mode))
            [rows cols] (io/size)
            {:keys [editor sep new?]} (open path rows)
            editor (atom editor)
            saves (atom {:count 0 :ok true :message nil})
            save-fn (saver (fn [p text] (spit p text)) path sep saves)
            session (session-for editor save-fn path
                                 {:rows rows :cols cols :draw? draw? :message (when new? (vs.core/bytes "new file · " hint))})
            iomap {:read (fn [] (io/read-chunk)) :write io/write!}]
        (watch-saves! editor save-fn)
        (when draw? (io/write! tr/enter-screen))
        (let [end (run! editor saves session iomap)]
          (when draw? (io/write! tr/leave-screen))
          (let [s @saves
                n (.-length (t/text->string (doc-of @editor) sep))]
            ;; eight parts at most: a call of nine takes the spread path, which `bytes` does not serve
            (io/write! (vs.core/bytes path ": " (str n) (if (= 1 n) " byte, " " bytes, ")
                              (str (:count s)) (if (= 1 (:count s)) " save" " saves")
                              (if (:ok s) "" (vs.core/bytes " — " (:message s)))
                              (if (:memory-full end) " — the session ended: memory nearly full\n" "\n")))))))))
