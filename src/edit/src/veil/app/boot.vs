(ns veil.app.boot
  "Veil editor browser boot — the main-thread decision + state-composition
   logic.

   The browser platform is this namespace too —
   `run!` (at the end of this file) is the boot after the runtime, the
   loader and veil.app are up: the core-worker spawn / message pump /
   live-page queue, the Replicant render pipeline + per-thread stats, the
   Nexus wiring, DOM caret + selection mechanics (TreeWalker offset
   mapping), the event listeners, fetch (/api/open, /api/save), the
   terminal SSE attach, the tokenize cache and the window.* observability
   surface — host interop written in .vs. The boot text
   (veil.app.boot-entry, boot_entry.vs compiled standalone and served at
   /boot.js) only brings the runtime + loader up, installs this namespace
   and veil.app.text-buffer from their compiled modules, and calls run!.
   This namespace also owns:

     initial-state          server-injected init payload -> app-state map
     keydown-decision       the keyboard shortcut router
     beforeinput-edit       beforeinput inputType -> edit kind
     key->bytes             raw-terminal key event -> PTY byte sequence
     word-at-caret          doc + cursor -> identifier under the caret
     hoverable-token-text   span class + text -> hover symbol | nil
     context-menu-path      file-tree testid -> path | nil
     terminal-size          measured pane px -> {cols rows} clamps
     open-file-swap / edit-swap / cut-swap / selection-swap /
       selection-same? / move-swap / save-swap
                            pure app-state transitions
     index-file! / get-cst-line-tokens
                            the inline-parse fallback's per-line CST
                            token cache (the worker path keeps its own
                            cache in veil.app.core-worker)

   Platform contract (plain JS object handed to init! by the shim):
     cstType/cstRaw/cstLine/cstChildren/cstChildIter   metal-CST access
     jsToClj                (js) -> eve      boundary conversion"
  (:require [veil.app.tabs :as tabs]
            [veil.app.text-buffer :as tb]))

(def state (js-obj))

(defn init!
  "Install the platform object; reset the per-file line-token cache.
   Called once by the shim after the runtime is up."
  [pf]
  (vs.core/aset state "platform" pf)
  (vs.core/aset state "fileLineCache" (new js/Map)))

(defn- platform [] (vs.core/aget state "platform"))

;; ── control bytes (built at runtime — no literal control chars) ────

(def ^:private ESC (js/String.fromCharCode 27))
(def ^:private CR  (js/String.fromCharCode 13))
(def ^:private TAB (js/String.fromCharCode 9))
(def ^:private DEL (js/String.fromCharCode 127))
(def ^:private NUL (js/String.fromCharCode 0))

;; ── raw-terminal key translation (PTY) ─────────────────────────────

(def ^:private fkey-tails
  (js-obj "1" "OP" "2" "OQ" "3" "OR" "4" "OS"
          "5" "[15~" "6" "[17~" "7" "[18~" "8" "[19~"
          "9" "[20~" "10" "[21~" "11" "[23~" "12" "[24~"))

(def ^:private fkey-re (js/RegExp. "^F\\d+$"))

(defn key->bytes
  "Translate a keydown event ({key ctrl shift alt meta} JS obj) to the
   PTY byte sequence for raw-terminal mode, or nil when the key has no
   raw mapping (the caller lets the event pass)."
  [ev]
  (let [k     (vs.core/aget ev "key")
        ctrl  (vs.core/aget ev "ctrl")
        meta  (vs.core/aget ev "meta")
        alt   (vs.core/aget ev "alt")
        shift (vs.core/aget ev "shift")]
    (cond
      ;; plain printable characters (Shift-modified included)
      (and (= (.-length k) 1) (not ctrl) (not meta) (not alt)) k
      ;; Ctrl+letter -> control byte; Ctrl+Space -> NUL
      (and ctrl (not meta) (= (.-length k) 1))
      (let [c (.charCodeAt (.toLowerCase k) 0)]
        (cond
          (and (>= c 97) (<= c 122)) (js/String.fromCharCode (- c 96))
          (= k " ") NUL
          :else nil))
      (= k "Enter")      CR
      (= k "Backspace")  DEL
      (= k "Tab")        (if shift (str ESC "[Z") TAB)
      (= k "Escape")     ESC
      (= k "ArrowUp")    (str ESC "[A")
      (= k "ArrowDown")  (str ESC "[B")
      (= k "ArrowRight") (str ESC "[C")
      (= k "ArrowLeft")  (str ESC "[D")
      (= k "Home")       (str ESC "[H")
      (= k "End")        (str ESC "[F")
      (= k "PageUp")     (str ESC "[5~")
      (= k "PageDown")   (str ESC "[6~")
      (= k "Insert")     (str ESC "[2~")
      (= k "Delete")     (str ESC "[3~")
      (.test fkey-re k)
      (let [n    (long (js/parseInt (.slice k 1) 10))
            tail (vs.core/aget fkey-tails (str n))]
        (when tail (str ESC tail)))
      :else nil)))

;; ── CST line-token index (inline-parse fallback) ───────────────────
;; Same walk as veil.app.core-worker's: leaf tokens bucketed by line;
;; multi-line trivia becomes per-line {raw type} slices so the renderer
;; never bleeds newlines across veil-line containers.

(defn- add-to-line [lines n tok]
  (let [bucket (or (.get lines n)
                   (let [b (js/Array.of)] (.set lines n b) b))]
    (.push bucket tok)))

(defn- walk-cst [pf lines node]
  (when-not (nil? node)
    (let [children ((vs.core/aget pf "cstChildren") node)]
      (if-not (nil? children)
        (let [it ((vs.core/aget pf "cstChildIter") node)]
          (loop []
            (let [step (.next it)]
              (when-not (.-done step)
                (walk-cst pf lines (.-value step))
                (recur)))))
        (let [line ((vs.core/aget pf "cstLine") node)]
          (when-not (nil? line)
            (let [type ((vs.core/aget pf "cstType") node)]
              (when (not= type "newline")
                (let [raw ((vs.core/aget pf "cstRaw") node)]
                  (when (and raw (not= raw ""))
                    (if (.includes raw "\n")
                      (let [parts (.split raw "\n")]
                        (loop [i 0]
                          (when (< i (.-length parts))
                            (let [part (vs.core/aget parts i)]
                              (when (not= part "")
                                (add-to-line lines (+ line i)
                                             (js-obj "raw" part "type" type))))
                            (recur (inc i)))))
                      (add-to-line lines line node))))))))))))

(defn index-file!
  "Build + cache the per-line token index for path from its metal CST.
   Returns the number of indexed lines."
  [path metal-cst]
  (let [pf    (platform)
        lines (new js/Map)]
    (walk-cst pf lines metal-cst)
    (.set (vs.core/aget state "fileLineCache") path lines)
    (.-size lines)))

(defn get-cst-line-tokens
  "CST-token lookup for veil.app's editor-line renderer. nil when the
   file or line has no cached tokens."
  [file-path line-num]
  (let [cache (vs.core/aget state "fileLineCache")
        m     (and cache (.get cache file-path))
        nodes (and m (.get m line-num))]
    (when (and nodes (> (.-length nodes) 0))
      nodes)))

;; ── initial state ──────────────────────────────────────────────────

(defn initial-state
  "Build the initial app-state map from the server-injected init
   payload (window.__VEIL_INIT). Keys mirror the historical
   js->clj shape (':'-prefixed)."
  [init]
  (let [pf      (platform)
        content (or (vs.core/aget init "content") "")
        file    (or (vs.core/aget init "file") "")
        root    (or (vs.core/aget init "root") "editor")
        tree    ((vs.core/aget pf "jsToClj") (or (vs.core/aget init "fileTree") (js/Array.of)))]
    {:doc content
     :original-doc content
     :file file
     :root root
     :cursor 0
     :dirty false
     :file-tree tree
     :sidebar-open true
     :sidebar-expanded {}
     :tabs (if (not= file "")
             [{:file file
               :doc content
               :original-doc content
               :cursor 0
               :scroll 0
               :dirty false}]
             [])
     :active-tab 0}))

;; ── app-state transitions (pure) ───────────────────────────────────

(defn open-file-swap
  "Fold an opened file into app-state via the tab-state machinery.
   Mirrors the historical effect/open-file swap: save the current
   doc/cursor/scroll into the active tab, add-or-switch to the new
   file's tab, then surface the new active tab's fields."
  [s fpath text]
  (let [cur-tabs   (or (get s ":tabs") [])
        cur-active (or (get s ":active-tab") 0)
        cur-file   (get s ":file")
        ts0        {:tabs cur-tabs :active cur-active}
        ts1        (if (and (pos? (count cur-tabs))
                            cur-file (not= cur-file ""))
                     (tabs/update-active-tab ts0
                       {:doc (get s ":doc")
                        :cursor (or (get s ":cursor") 0)
                        :scroll (or (get s ":scroll") 0)
                        :dirty (get s ":dirty")
                        :original-doc (get s ":original-doc")})
                     ts0)
        ts         (tabs/add-tab ts1 fpath text)
        new-tab    (tabs/active-tab ts)]
    (if (nil? new-tab)
      s
      (-> s
          (assoc ":doc" (:doc new-tab))
          (assoc ":original-doc" (:original-doc new-tab))
          (assoc ":file" (:file new-tab))
          (assoc ":cursor" (:cursor new-tab))
          (assoc ":scroll" (:scroll new-tab))
          (assoc ":dirty" (:dirty new-tab))
          (assoc ":tabs" (:tabs ts))
          (assoc ":active-tab" (:active ts))))))

(defn save-swap
  "Post-save transition: clear dirty, re-baseline original-doc."
  [s]
  (-> s
      (assoc ":dirty" false)
      (assoc ":original-doc" (get s ":doc"))))

(defn edit-swap
  "Apply a text-buffer edit result {doc cursor anchor} to app-state."
  [s doc cursor anchor]
  (let [orig (or (get s ":original-doc") "")]
    (-> s
        (assoc ":doc" doc)
        (assoc ":cursor" cursor)
        (assoc ":selection-anchor" anchor)
        (assoc ":dirty" (not= doc orig)))))

(defn cut-swap
  "Cut transition: doc with the selection removed, caret at the
   selection start, selection cleared."
  [s new-doc from]
  (let [orig (or (get s ":original-doc") "")]
    (-> s
        (assoc ":doc" new-doc)
        (assoc ":cursor" from)
        (assoc ":selection-anchor" nil)
        (assoc ":dirty" (not= new-doc orig)))))

(defn selection-same?
  "True when app-state already carries this cursor + effective anchor
   (anchor = nil when the DOM selection is collapsed)."
  [s cursor anchor]
  (and (= (get s ":cursor") cursor)
       (= (get s ":selection-anchor") anchor)))

(defn selection-swap
  "DOM selection -> state sync. anchor is the effective anchor
   (nil when collapsed)."
  [s cursor anchor]
  (-> s
      (assoc ":cursor" cursor)
      (assoc ":selection-anchor" anchor)))

(defn move-swap
  "Cursor-move transition; skips rewriting :selection-anchor when it
   is unchanged — otherwise every non-extending arrow press rewrites
   a null-to-null slot and allocates a fresh HAMT node path."
  [s cursor anchor]
  (let [next (assoc s ":cursor" cursor)]
    (if (= anchor (get s ":selection-anchor"))
      next
      (assoc next ":selection-anchor" anchor))))

;; ── small pure lookups ─────────────────────────────────────────────

(def ^:private ident-re
  (js/RegExp. "[A-Za-z0-9_!$%&*+\\-./<=>?_|~]"))

(defn word-at-caret
  "Identifier under the caret (F12 go-to-def, F2 rename). Scans
   identifier chars left and right from cursor; empty string when the
   caret is not on a word."
  [doc cursor]
  (let [n (.-length doc)]
    (loop [from cursor]
      (if (and (> from 0) (.test ident-re (.slice doc (dec from) from)))
        (recur (dec from))
        (loop [to cursor]
          (if (and (< to n) (.test ident-re (.slice doc to (inc to))))
            (recur (inc to))
            (.slice doc from to)))))))

(def ^:private non-hover-re
  (js/RegExp. "veil-indent-guide|veil-search-count|veil-scm-|veil-ab-"))

(def ^:private hover-sym-re
  (js/RegExp. "^[A-Za-z!$%&*+\\-./<=>?_|~][A-Za-z0-9!$%&*+\\-./<=>?_|~]*$"))

(defn hoverable-token-text
  "Hover-doc gate for a token span: decorative spans are skipped and
   only identifier-shaped trimmed text qualifies. Returns the symbol
   text or nil."
  [cls text]
  (when-not (.test non-hover-re (or cls ""))
    (let [t (.trim (or text ""))]
      (when (and (not= t "") (.test hover-sym-re t))
        t))))

(defn context-menu-path
  "File-tree context-menu target: testid \"file-src/foo.vs\" | \"dir-src\"
   -> \"src/foo.vs\" | \"src\", nil when the testid carries no path."
  [testid]
  (let [tid (or testid "")
        i   (__vs-rt-str-find tid "-" 0)]
    (when (and (some? i) (> i 0))
      (let [p (.slice tid (inc i))]
        (when (not= p "") p)))))

(defn terminal-size
  "Clamped terminal geometry from the pane's px size and the probed
   char cell: cols >= 20, rows >= 5."
  [w h cw ch]
  (js-obj "cols" (long (js/Math.max 20 (js/Math.floor (/ (double w) cw))))
          "rows" (long (js/Math.max 5  (js/Math.floor (/ (double h) ch))))))

;; ── beforeinput routing ────────────────────────────────────────────

(defn beforeinput-edit
  "Map a beforeinput inputType to the text-buffer edit kind, or nil
   for input types the editor does not model (the caller has already
   preventDefault'd)."
  [type]
  (cond
    (or (= type "insertText")
        (= type "insertFromPaste")
        (= type "insertReplacementText")
        (= type "insertFromComposition")) "insert"
    (or (= type "insertParagraph")
        (= type "insertLineBreak"))       "insert-newline"
    (= type "deleteContentBackward")      "delete-backward"
    (= type "deleteContentForward")       "delete-forward"
    (= type "deleteWordBackward")         "delete-word-backward"
    (= type "deleteWordForward")          "delete-word-forward"
    :else nil))

;; ── keyboard shortcut router ───────────────────────────────────────

(defn- nav-direction [k cmk]
  (cond
    (= k "ArrowLeft")  "left"
    (= k "ArrowRight") "right"
    (= k "ArrowUp")    "up"
    (= k "ArrowDown")  "down"
    (= k "Home")       (if cmk "home-doc" "home-line")
    (= k "End")        (if cmk "end-doc" "end-line")
    :else nil))

(defn keydown-decision
  "The keyboard shortcut router. ev = {key ctrl shift alt meta} (JS
   obj), fx = focus context {terminalInput searchInput ftPrompt
   renameInput scmMsg editorFocused} (JS obj, booleans), st = current
   app state. Returns a decision (JS obj) the shim executes, or nil to
   let the event pass untouched:

     hoverHide true      fire action/hover-hide first (never prevents)
     kind \"dispatch\"     preventDefault + __VS_DISPATCH(action, arg)
     kind \"save\"         preventDefault + POST /api/save + save-swap
     kind \"select-all\"   preventDefault + selectAll + selection-swap
     kind \"nav\"          moveCursor {direction extend byWord}; prevent
                         only if the cursor actually moves
     kind nil            hoverHide only, no preventDefault

   Branch order mirrors the historical handler exactly — earlier
   entries shadow later ones."
  [ev fx st]
  (let [k     (vs.core/aget ev "key")
        ctrl  (vs.core/aget ev "ctrl")
        shift (vs.core/aget ev "shift")
        alt   (vs.core/aget ev "alt")
        meta  (vs.core/aget ev "meta")
        cmk   (or ctrl meta)
        kl    (.toLowerCase k)
        hover (if (get st ":hover") true false)
        d     (fn [action arg]
                (js-obj "kind" "dispatch" "hoverHide" hover
                        "action" action "arg" arg))
        pass  (if hover (js-obj "kind" nil "hoverHide" true) nil)]
    (cond
      ;; Escape closes, in priority order: diff viewer, peek flyout,
      ;; secondary cursors, breadcrumb dropdown.
      (and (= k "Escape") (get st ":diff-viewer")) (d "action/scm-diff-close" nil)
      (and (= k "Escape") (get st ":peek"))        (d "action/peek-close" nil)
      (and (= k "Escape")
           (let [cs (get st ":cursors")]
             (and cs (pos? (count cs)))))          (d "action/cursor-clear" nil)
      (and (= k "Escape") (get st ":bc-dropdown")) (d "action/bc-close" nil)

      ;; Palette: Ctrl+Shift+P (commands) wins over Ctrl+P (files).
      (and cmk shift (or (= k "P") (= k "p")))       (d "action/palette-open" "commands")
      (and cmk (not shift) (or (= k "p") (= k "P"))) (d "action/palette-open" "files")

      ;; Alt+Left / Alt+Right — nav history.
      (and alt (not ctrl) (not meta) (not shift) (= k "ArrowLeft"))
      (d "action/nav-back" nil)
      (and alt (not ctrl) (not meta) (not shift) (= k "ArrowRight"))
      (d "action/nav-forward" nil)

      ;; Ctrl+` toggles the bottom panel; Ctrl+Shift+` opens terminal.
      (and cmk (not shift) (= k "`")) (d "action/toggle-panel" nil)
      (and cmk shift (= k "~"))       (d "action/terminal-open" nil)

      ;; Terminal line input: Enter runs, arrows walk history.
      (and (vs.core/aget fx "terminalInput") (= k "Enter"))     (d "action/terminal-run" nil)
      (and (vs.core/aget fx "terminalInput") (= k "ArrowUp"))   (d "action/terminal-history" -1)
      (and (vs.core/aget fx "terminalInput") (= k "ArrowDown")) (d "action/terminal-history" 1)

      ;; Ctrl+F — in-file search.
      (and cmk (not shift) (or (= k "f") (= k "F"))) (d "action/search-open" nil)

      ;; Activity-bar shortcuts + palette variants (Ctrl+Shift+…).
      (and cmk shift (= kl "e")) (d "action/set-activity-view" "explorer")
      (and cmk shift (= kl "f")) (d "action/set-activity-view" "search")
      (and cmk shift (= kl "g")) (d "action/set-activity-view" "scm")
      (and cmk shift (= kl "x")) (d "action/set-activity-view" "extensions")
      (and cmk shift (= kl "o")) (d "action/palette-open" "symbols")
      (and cmk shift (= kl "v")) (d "action/toggle-preview" nil)

      ;; Open palette owns all keyboard input (typing goes to its
      ;; input element — nothing else may preventDefault).
      (get st ":palette")
      (cond
        (= k "Escape")    (d "action/palette-close" nil)
        (= k "ArrowDown") (d "action/palette-next" nil)
        (= k "ArrowUp")   (d "action/palette-prev" nil)
        (= k "Enter")     (d "action/palette-accept" nil)
        :else pass)

      ;; Search bar (only while its input is focused): Enter walks
      ;; matches, Escape closes. Other keys fall through.
      (and (get st ":search") (vs.core/aget fx "searchInput") (= k "Escape"))
      (d "action/search-close" nil)
      (and (get st ":search") (vs.core/aget fx "searchInput") (= k "Enter") shift)
      (d "action/search-prev" nil)
      (and (get st ":search") (vs.core/aget fx "searchInput") (= k "Enter"))
      (d "action/search-next" nil)

      ;; Ctrl+Enter inside the SCM commit message -> commit.
      (and cmk (= k "Enter") (vs.core/aget fx "scmMsg")) (d "action/scm-commit" nil)

      ;; File-tree prompt: Enter submits, Escape cancels.
      (and (vs.core/aget fx "ftPrompt") (= k "Enter"))  (d "action/ft-prompt-submit" nil)
      (and (vs.core/aget fx "ftPrompt") (= k "Escape")) (d "action/ft-prompt-cancel" nil)

      ;; F12 — go to definition of the word at the caret.
      (= k "F12")
      (let [sym (word-at-caret (or (get st ":doc") "")
                               (or (get st ":cursor") 0))]
        (if (not= sym "") (d "action/goto-definition" sym) pass))

      ;; F2 — rename the symbol at the caret.
      (= k "F2")
      (let [sym (word-at-caret (or (get st ":doc") "")
                               (or (get st ":cursor") 0))]
        (if (not= sym "") (d "action/rename-start" sym) pass))

      ;; Rename prompt: Enter submits, Escape cancels.
      (and (vs.core/aget fx "renameInput") (= k "Enter"))  (d "action/rename-submit" nil)
      (and (vs.core/aget fx "renameInput") (= k "Escape")) (d "action/rename-cancel" nil)

      ;; Ctrl+S — save, regardless of focus.
      (and cmk (= k "s")) (js-obj "kind" "save" "hoverHide" hover)

      ;; Everything below requires editor focus.
      (not (vs.core/aget fx "editorFocused")) pass

      ;; Ctrl+A — select all.
      (and cmk (= k "a")) (js-obj "kind" "select-all" "hoverHide" hover)

      ;; Arrow/Home/End navigation with optional shift-selection.
      :else
      (let [dir (nav-direction k cmk)]
        (if dir
          (js-obj "kind" "nav" "hoverHide" hover
                  "direction" dir
                  "extend" (if shift true false)
                  "byWord" (if (and cmk (or (= k "ArrowLeft")
                                            (= k "ArrowRight")))
                             true false))
          pass)))))

;; ═══════════════════════════════════════════════════════════════════
;; The browser platform: host interop written from .vs — the core-worker
;; bridge (Worker, the live-page queue, the message pump), the Replicant
;; render pipeline with its per-thread stats, the Nexus wiring (actions /
;; effects / store / dispatch), fetch (/api/open, /api/save), the DOM
;; caret + selection mechanics (TreeWalker offset mapping), the event
;; listeners (beforeinput, clipboard, keydown, hover, context menu), the
;; terminal (raw keys, paste, resize, the SSE attach), the tokenize cache
;; and the window.* observability surface. `run!` is the entry the boot
;; text calls once the runtime, the loader and veil.app are up;
;; everything hangs off one ctx object (V, the runtime, the app-state
;; atom, the app element, the render fns, the worker, the stats, the
;; timers) so every step is a shallow top-level defn.
;;
;; ═══════════════════════════════════════════════════════════════════

(def ^:private ZWSP (js/String.fromCharCode 8203))   ; the zero-width space the line renderer pads with
(def ^:private TOKEN-CACHE-MAX 2048)

(defn- -now [] (js/performance.now))
(defn- -fixed0 [x] (.toFixed x 0))
(defn- -fixed2 [x] (js/Number (.toFixed x 2)))
(defn- -truthy [x] (js/Boolean x))
(defn- -fn? [x] (js/Object.is (js/typeof x) "function"))
(defn- -str? [x] (js/Object.is (js/typeof x) "string"))
(defn- -or-str [v] (if v v ""))
(defn- -or-zero [v] (if v v 0))

(defn- -dispatch!
  "The synchronous dispatcher the imperative handlers use (window.__VS_DISPATCH)."
  [action arg]
  (when js/window.__VS_DISPATCH (js/window.__VS_DISPATCH action arg))
  nil)

(defn- -progress! [msg pct]
  (try (when js/window.__veilBootProgress (js/window.__veilBootProgress msg pct))
       (catch :default _ nil))
  nil)

;; ── the core worker bridge ───────────────────────────────────────
;; Wraps veil.app.core-worker-entry — the :core sub-thread that owns
;; parse and render. It attaches to main's slab (SAB L2 is shared) via
;; V.initWorker, loads the veil.app namespace graph, and answers
;;   parse(path, text)   → {lineCount, stats}
;;   render(stateLoc)    → {hiccup (wood), stats}
;; Main keeps `appState`; the atom is slab-resident, so the worker
;; reconstructs a Ref from its offset and reads through the shared slab.

(defn- -page-queue
  "Live-page sync (9c1): pages main creates on its pool after the initial
   transferConfig are invisible to the worker's attached pool, so the L2
   pool's _onNewPage is hooked and the descriptors ride the next message."
  [V]
  (let [slab   ((.-slab V))
        pool   (if (nil? slab) nil (vs.core/aget slab "pool"))
        l2     (if (nil? pool) nil (let [x (vs.core/aget pool "_l2")] (if (nil? x) pool x)))
        queue  (js/Array.of)
        queued (js/Reflect.construct js/Set (js/Array.of))]
    (when (and l2 (-fn? (vs.core/aget l2 "serializePage")))
      (let [prev (vs.core/aget l2 "_onNewPage")]
        (vs.core/aset l2 "_onNewPage"
              (fn [entry]
                (try (let [hex (vs.core/aget entry "pageCIDHex")]
                       (when (not (.has queued hex))
                         (.add queued hex)
                         (.push queue (.serializePage l2 entry))))
                     (catch :default _ nil))
                (when prev (try (prev entry) (catch :default _ nil)))
                nil))))
    (js-obj "drain" (fn [] (if (js/Object.is (.-length queue) 0)
                             nil
                             (let [batch (.splice queue 0)] (.clear queued) batch))))))

(defn- -worker-onmessage [pending ev]
  (let [m (.-data ev)]
    (when m
      (let [type (vs.core/aget m "type")]
        (if (js/Object.is type "ready")
          nil
          (if (js/Object.is type "error")
            (let [id (vs.core/aget m "id") p (if id (.get pending id) nil)]
              (if p
                (do (.delete pending id) ((vs.core/aget p "reject") (js/Error. (vs.core/aget m "error"))))
                (js/console.error "[core-worker]" (vs.core/aget m "error")))
              nil)
            (when (or (js/Object.is type "parse-result") (js/Object.is type "render-result"))
              (let [p (.get pending (vs.core/aget m "id"))]
                (when p
                  (.delete pending (vs.core/aget m "id"))
                  ((vs.core/aget p "resolve") m))
                nil))))))))

(defn- -worker-onerror [pending e]
  (js/console.error "[core-worker] error event:" (.-message e))
  (.forEach pending (fn [p] ((vs.core/aget p "reject") (js/Error. (-or-str (.-message e))))))
  (.clear pending)
  nil)

(defn- -worker-ready
  "Resolves on the worker's 'ready'; cold-cache boots can take 30–60 s
   (the worker recompiles every namespace against its own runtime), so
   the timeout is 90 s."
  [worker]
  (js/Promise. (fn [resolve reject]
                 (let [cell (js-obj "timer" nil "once" nil)]
                   (vs.core/aset cell "timer" (js/setTimeout (fn [] (reject (js/Error. "core worker boot timeout (90s)"))) 90000))
                   (vs.core/aset cell "once" (fn [ev]
                                       (let [d (.-data ev)]
                                         (when (and d (js/Object.is (vs.core/aget d "type") "ready"))
                                           (js/clearTimeout (vs.core/aget cell "timer"))
                                           (.removeEventListener worker "message" (vs.core/aget cell "once"))
                                           (resolve nil)))))
                   (.addEventListener worker "message" (vs.core/aget cell "once"))))))

(defn- -worker-call [worker pending ids drain type extra]
  (js/Promise. (fn [resolve reject]
                 (let [id (vs.core/aget ids "next")]
                   (vs.core/aset ids "next" (+ id 1))
                   (.set pending id (js-obj "resolve" resolve "reject" reject))
                   (.postMessage worker (js/Object.assign (js-obj "type" type "id" id "newPages" (drain)) extra))))))

(defn- -spawn-core-worker
  "Spawn the :core worker; resolves to {parse render} once it is ready."
  [V opts]
  (if (js/Object.is (js/typeof js/Worker) "undefined")
    (js/Promise.reject (js/Error. "Web Workers unavailable"))
    (let [url     (.-href (js/Reflect.construct js/URL (js/Array.of "/veil/app/core_worker_entry_vs_artifact.mjs" js/window.location.origin)))
          worker  (js/Reflect.construct js/Worker (js/Array.of url (js-obj "type" "module")))
          pending (js/Reflect.construct js/Map (js/Array.of))
          ids     (js-obj "next" 1)
          drain   (vs.core/aget (-page-queue V) "drain")]
      (vs.core/aset worker "onmessage" (fn [ev] (-worker-onmessage pending ev)))
      (vs.core/aset worker "onerror" (fn [e] (-worker-onerror pending e)))
      (let [ready (-worker-ready worker)]
        (.postMessage worker (js-obj "type" "init"
                                     "slabConfig" ((.-getTransferConfig V))
                                     "threadId" 1
                                     "appStateOff" (vs.core/aget opts "appStateOff")))
        (.then ready
               (fn [_]
                 (js-obj "parse"  (fn [path text] (-worker-call worker pending ids drain "parse" (js-obj "path" path "text" text)))
                         "render" (fn [stateLoc] (-worker-call worker pending ids drain "render" (js-obj "stateLoc" stateLoc))))))))))

;; ── the boot context ─────────────────────────────────────────────

(defn- -make-ctx [pf]
  (let [$ (vs.core/aget pf "$") ns (vs.core/aget $ "$ns") rootView (vs.core/aget ns "veil.app/root-view")]
    (when (nil? rootView) (throw (js/Error. "veil.app/root-view not found after loading namespace")))
    (let [render (vs.core/aget ns "vs.replicant/render") setDispatch (vs.core/aget ns "vs.replicant/set-dispatch!")]
      (js/console.log "[Veil] render:" (js/typeof render) "setDispatch:" (js/typeof setDispatch))
      (js-obj "V" (vs.core/aget pf "V") "$" $ "ns" ns "loader" (vs.core/aget pf "loader") "init" (vs.core/aget pf "init") "cst" (vs.core/aget pf "cst")
              "rootView" rootView "render" render "setDispatch" setDispatch
              "nxDispatch" (vs.core/aget ns "vs.nexus/dispatch")
              "appState" nil "appEl" nil "coreWorker" nil "parseWorker" nil "config" nil
              "statsMain" (js-obj "renderCount" 0 "totalMs" 0 "lastMs" 0 "source" "main")
              "statsCore" (js-obj "renderCount" 0 "totalMs" 0 "lastMs" 0 "source" "core")
              "rendering" false "renderPending" false
              "termES" nil "lastResize" (js-obj "cols" 0 "rows" 0) "resizeTimer" nil
              "hoverTimer" nil "lastSymbol" nil "syncing" false))))

(defn- -microbench! [ctx]
  (let [V (vs.core/aget ctx "V") ns (vs.core/aget ctx "ns")
        m0 (-now)
        b1 (loop [i 0] (when (< i 1000) ((vs.core/aget V "vector") ":div" ":span" "text") (recur (+ i 1))))
        m1 (-now)
        b2 (loop [i 0] (when (< i 1000) ((vs.core/aget V "hashMap") ":class" "foo") (recur (+ i 1))))
        m2 (-now)
        b3 (loop [i 0] (when (< i 1000) ((vs.core/aget V "get") ((vs.core/aget V "hashMap") ":a" 1) ":a") (recur (+ i 1))))
        m3 (-now)
        tokenizeClj (vs.core/aget ns "veil.app.highlight/tokenize-clj")
        b4 (loop [i 0] (when (< i 100) (tokenizeClj "(defn hello [name] (str \"Hello\"))") (recur (+ i 1))))
        m4 (-now)]
    (js/console.log (.concat "[prof:micro] vector: " (-fixed0 (- m1 m0)) "ms/1k, hashMap: " (-fixed0 (- m2 m1))
                             "ms/1k, get: " (-fixed0 (- m3 m2)) "ms/1k, tokenize: " (-fixed0 (- m4 m3)) "ms/100"))
    nil))

(defn- -install-platform! [ctx]
  (let [V (vs.core/aget ctx "V") cst (vs.core/aget ctx "cst") ns (vs.core/aget ctx "ns")]
    (init! (js-obj "cstType" (vs.core/aget cst "cstType") "cstRaw" (vs.core/aget cst "cstRaw") "cstLine" (vs.core/aget cst "cstLine")
                   "cstChildren" (vs.core/aget cst "cstChildren") "cstChildIter" (vs.core/aget cst "cstChildIter")
                   "jsToClj" (vs.core/aget V "js__GT_clj")))
    ;; the CST-token lookup for veil.app's editor-line renderer (the
    ;; worker re-registers its own cache in its runtime once online)
    (vs.core/aset ns "veil.app/get-cst-line-tokens"
          (fn [filePath lineNum] (let [r (get-cst-line-tokens filePath lineNum)] (if (nil? r) nil r))))
    (js/console.log "[Veil] root-view:" (js/typeof (vs.core/aget ctx "rootView")))
    (js/console.log "[Veil] loaded namespaces:" (.loadedNamespaces (vs.core/aget ctx "loader")))
    (-microbench! ctx)))

(defn- -flush-dirty! [V]
  (try (let [s ((.-slab V))] (when (and s (vs.core/aget s "flushDirty")) (.flushDirty s))) (catch :default _ nil))
  nil)

(defn- -make-app-state! [ctx]
  (let [V (vs.core/aget ctx "V")
        appState ((vs.core/aget V "atom") (initial-state (vs.core/aget ctx "init")))]
    (vs.core/aset ctx "appState" appState)
    ;; flush dirty L1 pages from the initial allocations so the worker's
    ;; L2-only reads see the initial state
    (-flush-dirty! V)
    (vs.core/aset ctx "appEl" (js/document.getElementById "app"))
    nil))

(defn- -spawn-core!
  "Spawn the core worker asynchronously; boot does not block on it — main
   renders with the local rootView until the worker is online."
  [ctx]
  (vs.core/aset js/window "__vsSubThreads" (js-obj "main" "self" "core" nil "workers" (js/Array.of)))
  (.catch (.then (-spawn-core-worker (vs.core/aget ctx "V") (js-obj "appStateOff" (vs.core/aget (vs.core/aget ctx "appState") "off")))
                 (fn [w]
                   (vs.core/aset ctx "coreWorker" w)
                   (vs.core/aset ctx "parseWorker" w)
                   (vs.core/aset js/window "__vsSubThreads" (js-obj "main" "self" "core" "worker-0" "workers" (js/Array.of "worker-0")))
                   (js/console.log "[veil] core worker online")))
          (fn [e] (js/console.warn "[veil] core worker unavailable — staying on main-thread render + inline parse:" (.-message e)))))

;; ── Nexus wiring ─────────────────────────────────────────────────

(defn- -js-map->obj
  "A js-map (flat [k v k v …] array tagged _type) → plain object."
  [V m]
  (if (not (and m (js/Object.is (vs.core/aget m "_type") "js-map")))
    (if ((vs.core/aget V "isRef") m) ((vs.core/aget V "clj__GT_js") m) m)
    (let [obj (js-obj) n (.-length m)]
      (loop [i 0] (when (< i n) (vs.core/aset obj (vs.core/aget m i) (vs.core/aget m (+ i 1))) (recur (+ i 2))))
      obj)))

(defn- -store
  "The store fn for nexus effects: a fn → swap the atom + render; else deref."
  [ctx fnOrNull]
  (if (-fn? fnOrNull)
    (do (try ((vs.core/aget (vs.core/aget ctx "V") "swap_BANG_") (vs.core/aget ctx "appState") fnOrNull)
             (catch :default e (js/console.log "[store] swap error:" (.-message e))))
        (-render-app! ctx)
        nil)
    ((vs.core/aget (vs.core/aget ctx "V") "deref") (vs.core/aget ctx "appState"))))

(defn- -save-file!
  "POST the current doc, then re-baseline via save-swap (effect/save-file + Ctrl+S)."
  [ctx]
  (let [V (vs.core/aget ctx "V")
        state ((vs.core/aget V "clj__GT_js") ((vs.core/aget V "deref") (vs.core/aget ctx "appState")))
        file (let [f (vs.core/aget state ":file")] (if f f (vs.core/aget state "file")))
        doc  (let [d (vs.core/aget state ":doc")] (if d d (vs.core/aget state "doc")))]
    (if (not file)
      (js/Promise.resolve nil)
      (.catch (.then (js/fetch "/api/save" (js-obj "method" "POST"
                                                   "headers" (js-obj "Content-Type" "application/json")
                                                   "body" (js/JSON.stringify (js-obj "path" file "text" doc))))
                     (fn [resp] (.then (.json resp)
                                       (fn [result]
                                         (if (vs.core/aget result "ok")
                                           (do ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState") (fn [s] (save-swap s)))
                                               (-render-app! ctx))
                                           nil)))))
              (fn [e] (js/console.error "[Veil] save error:" (.-message e)))))))

(defn- -iter-items
  "for (const x of items) f(x) — items is a JS array or an Eve seq (iterable)."
  [items f]
  (if (js/Array.isArray items)
    (loop [i 0] (when (< i (.-length items)) (f (vs.core/aget items i)) (recur (+ i 1))))
    (let [it (.call (vs.core/aget items js/Symbol.iterator) items)]
      (loop [] (let [step (.next it)] (when (not (.-done step)) (f (.-value step)) (recur)))))))

(defn- -effect->array
  "An Eve effect vector → a JS array (the values stay as they are)."
  [V effect]
  (if ((vs.core/aget V "isRef") effect)
    (let [arr (js/Array.of) n ((vs.core/aget V "count") effect)]
      (loop [i 0] (when (< i n) (.push arr ((vs.core/aget V "nth") effect i)) (recur (+ i 1))))
      arr)
    effect))

(defn- -wrap-action
  "Call the action with the Eve state; convert the returned effect list
   to JS arrays for nexus (which destructures [keyword & args])."
  [V handler]
  (fn [state & args]
    (let [result (.apply handler nil (.concat (js/Array.of state) args))]
      (if (not (or ((vs.core/aget V "isRef") result) (js/Array.isArray result)))
        result
        (let [items (if ((vs.core/aget V "isRef") result) ((vs.core/aget V "seq") result) result)]
          (if (not items)
            (js/Array.of)
            (let [effects (js/Array.of)]
              (-iter-items items (fn [effect] (.push effects (-effect->array V effect))))
              effects)))))))

(defn- -effect-swap-in [ctx args]
  (let [V (vs.core/aget ctx "V") path (vs.core/aget args 0) value (vs.core/aget args 1)]
    ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState") (fn [s] ((vs.core/aget V "assocIn") s path value)))
    (-render-app! ctx)))

(defn- -open-file-log! [t0 t1 result]
  (let [text (vs.core/aget result "text")
        chars (if text (.-length text) 0)
        lines (if text (.-length (.split text "\n")) 0)]
    (js/console.log (.concat "[prof:open] fetch: " (-fixed0 (- t1 t0)) "ms, " (js/String chars) " chars, " (js/String lines) " lines"))))

(defn- -inline-register-source!
  "The inline parse path (no worker): register the source for a CST and
   index its per-line tokens.
   DISABLED: synchronous CST parse locks up the worker on large files.
   Tokenization falls back to the regex tokenizer."
  [ctx result tR]
  (let [$ (vs.core/aget ctx "$") path (vs.core/aget result "path")]
    (when false ;; (vs.core/aget $ "_registerSource")
      (try
        (do (._registerSource $ path path (vs.core/aget result "text"))
            (let [tR2 (-now)
                  sources (vs.core/aget $ "_sources")
                  entry (if sources (.get sources path) nil)
                  cst (if entry (let [m (vs.core/aget entry "_metalCst")] (if m m (vs.core/aget entry "cst"))) nil)]
              (when cst
                (let [lineCount (index-file! path cst)]
                  (js/console.log (.concat "[prof:open] registerSource (inline): " (-fixed0 (- tR2 tR)) "ms parse, "
                                           (-fixed0 (- (-now) tR2)) "ms index (" (js/String lineCount) " lines)"))))))
        (catch :default e
          (js/console.log (.concat "[prof:open] registerSource failed: " (.slice (js/String (.-message e)) 0 100)))))
      nil)))

(defn- -parse-opened!
  "The parse worker when online (PEG parse + cstToEve off the main
   thread), else the inline path; resolves when the index is ready."
  [ctx result]
  (let [tR (-now) pw (vs.core/aget ctx "parseWorker")]
    (if pw
      (.catch (.then ((vs.core/aget pw "parse") (vs.core/aget result "path") (vs.core/aget result "text"))
                     (fn [res]
                       (let [s (vs.core/aget res "stats")]
                         (js/console.log (.concat "[prof:open] parse-worker: parse=" (js/String (vs.core/aget s "parseMs"))
                                                  "ms cstToEve=" (js/String (vs.core/aget s "cstToEveMs"))
                                                  "ms index=" (js/String (vs.core/aget s "indexMs"))
                                                  "ms (" (js/String (vs.core/aget res "lineCount")) " lines)")))))
              (fn [e]
                (js/console.log (.concat "[prof:open] parse-worker failed, falling back: " (.slice (js/String (.-message e)) 0 100)))
                (-inline-register-source! ctx result tR)))
      (do (-inline-register-source! ctx result tR)
          (js/Promise.resolve nil)))))

(defn- -open-file-apply! [ctx result t0]
  (let [V (vs.core/aget ctx "V") t2 (-now)]
    ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState") (fn [s] (open-file-swap s (vs.core/aget result "path") (vs.core/aget result "text"))))
    (let [t3 (-now)]
      (js/console.log (.concat "[prof:open] swap: " (-fixed0 (- t3 t2)) "ms"))
      (.then (-render-app! ctx)
             (fn [_]
               (let [t4 (-now)]
                 (js/console.log (.concat "[prof:open] render: " (-fixed0 (- t4 t3)) "ms"))
                 (js/console.log (.concat "[prof:open] TOTAL: " (-fixed0 (- t4 t0)) "ms"))))))))

(defn- -effect-open-file [ctx args]
  (let [V (vs.core/aget ctx "V")
        a0 (vs.core/aget args 0)
        path (if (-str? a0) a0 ((vs.core/aget V "clj__GT_js") a0))
        t0 (-now)]
    (.catch (.then (js/fetch "/api/open" (js-obj "method" "POST"
                                                 "headers" (js-obj "Content-Type" "application/json")
                                                 "body" (js/JSON.stringify (js-obj "path" path))))
                   (fn [resp] (.then (.json resp)
                                     (fn [result]
                                       (-open-file-log! t0 (-now) result)
                                       (if (vs.core/aget result "ok")
                                         (.then (-parse-opened! ctx result) (fn [_] (-open-file-apply! ctx result t0)))
                                         nil)))))
            (fn [e] (js/console.error "[Veil] open-file error:" (.-message e))))))

(defn- -eve-arg [V a]
  (if (or (nil? a) (-str? a) (js/Object.is (js/typeof a) "number") (js/Object.is (js/typeof a) "boolean"))
    a
    (if ((vs.core/aget V "isRef") a) a ((vs.core/aget V "js__GT_clj") a))))

(defn- -wrap-effect
  "The remaining vs effects: (nexus-ctx, store, ...eve-args)."
  [ctx handler]
  (let [V (vs.core/aget ctx "V") store (fn [f] (-store ctx f))]
    (fn [nctx & args]
      (let [eveArgs (.map args (fn [a] (-eve-arg V a)))]
        (.apply handler nil (.concat (js/Array.of nctx store) eveArgs))))))

(defn- -substitute-arg
  ":event/target.value → the current input value (on-input handlers)."
  [ev arg]
  (if (or (js/Object.is arg ":event/target.value") (js/Object.is arg "event/target.value"))
    (if (and ev (.-target ev)) (let [v (.-value (.-target ev))] (if (nil? v) "" v)) "")
    arg))

(defn- -on-replicant-dispatch
  "Replicant → Nexus: dispatch(meta, handlerData); handlerData is the
   value from :on {:click [\"action/…\" …]}."
  [ctx meta handlerData]
  (let [V (vs.core/aget ctx "V")
        data (if ((vs.core/aget V "isRef") handlerData) ((vs.core/aget V "clj__GT_js") handlerData) handlerData)]
    (when (and (js/Array.isArray data) (> (.-length data) 0))
      (let [a0 (vs.core/aget data 0)
            actionName (if (and (-str? a0) (.startsWith a0 ":")) (.slice a0 1) a0)
            ev (if meta (let [e1 (vs.core/aget meta "replicant/dom-event")] (if e1 e1 (vs.core/aget meta "replicant/js-event"))) nil)
            substituted (.map (.slice data 1) (fn [arg] (-substitute-arg ev arg)))
            data2 (.concat (js/Array.of actionName) substituted)]
        (when (and (-str? actionName) (.includes actionName "/"))
          ;; effects handle their own renderApp() calls — no double render
          ((vs.core/aget ctx "nxDispatch") (vs.core/aget ctx "config") (fn [f] (-store ctx f)) nil (js/Array.of data2)))
        nil))))

(defn- -vs-dispatch!
  "window.__VS_DISPATCH: action-name (string) + arg through the nexus stack."
  [ctx actionName arg]
  (when (and (-str? actionName) (.includes actionName "/"))
    ((vs.core/aget ctx "nxDispatch") (vs.core/aget ctx "config") (fn [f] (-store ctx f)) nil (js/Array.of (js/Array.of actionName arg))))
  nil)

(defn- -wire-nexus! [ctx]
  (let [V (vs.core/aget ctx "V") ns (vs.core/aget ctx "ns")
        actions (-js-map->obj V (vs.core/aget ns "veil.app/actions"))
        effects (-js-map->obj V (vs.core/aget ns "veil.app/effects"))
        wrappedActions (js-obj)
        wrappedEffects (js-obj "effect/swap-in"   (fn [nctx & args] (-effect-swap-in ctx args))
                               "effect/open-file" (fn [nctx & args] (-effect-open-file ctx args))
                               "effect/save-file" (fn [nctx & args] (-save-file! ctx)))
        akeys (js/Object.keys actions)
        ekeys (js/Object.keys effects)]
    (loop [i 0]
      (when (< i (.-length akeys))
        (let [k (vs.core/aget akeys i)] (vs.core/aset wrappedActions k (-wrap-action V (vs.core/aget actions k))))
        (recur (+ i 1))))
    (loop [i 0]
      (when (< i (.-length ekeys))
        (let [k (vs.core/aget ekeys i)]
          (when (nil? (vs.core/aget wrappedEffects k)) (vs.core/aset wrappedEffects k (-wrap-effect ctx (vs.core/aget effects k)))))
        (recur (+ i 1))))
    (vs.core/aset ctx "config" (js-obj "nexus/system->state" (fn [] ((vs.core/aget V "deref") (vs.core/aget ctx "appState")))
                               "nexus/actions" wrappedActions
                               "nexus/effects" wrappedEffects))
    (let [setDispatch (vs.core/aget ctx "setDispatch")]
      (when setDispatch (setDispatch (fn [meta handlerData] (-on-replicant-dispatch ctx meta handlerData)))))
    ;; the read-only window handles the imperative DOM handlers read
    (vs.core/aset js/window "__VS_V" V)
    (vs.core/aset js/window "__VS_APPSTATE" (vs.core/aget ctx "appState"))
    (vs.core/aset js/window "__VS_DISPATCH" (fn [actionName arg] (-vs-dispatch! ctx actionName arg)))
    nil))

;; ── the render pipeline (9c1 + 9e0 stats) ────────────────────────

(defn- -init-stats! [ctx]
  (vs.core/aset js/window "__vsThreadStats"
        (js-obj "main" (js-obj "renderCount" 0 "avgRenderMs" 0 "lastRenderMs" 0 "queueDepth" 0)
                "core" (js-obj "renderCount" 0 "avgRenderMs" 0 "lastRenderMs" 0 "queueDepth" 0)))
  nil)

(defn- -stats-row [st queueDepth]
  (js-obj "renderCount" (vs.core/aget st "renderCount")
          "avgRenderMs" (if (> (vs.core/aget st "renderCount") 0) (-fixed2 (/ (double (vs.core/aget st "totalMs")) (vs.core/aget st "renderCount"))) 0)
          "lastRenderMs" (-fixed2 (vs.core/aget st "lastMs"))
          "queueDepth" queueDepth))

(defn- -publish-stats! [ctx]
  (vs.core/aset js/window "__vsThreadStats"
        (js-obj "main" (-stats-row (vs.core/aget ctx "statsMain") (if (vs.core/aget ctx "renderPending") 1 0))
                "core" (-stats-row (vs.core/aget ctx "statsCore") 0)))
  nil)

(defn- -bump-stats! [st ms]
  (vs.core/aset st "renderCount" (+ (vs.core/aget st "renderCount") 1))
  (vs.core/aset st "totalMs" (+ (vs.core/aget st "totalMs") ms))
  (vs.core/aset st "lastMs" ms)
  nil)

(defn- -resolve-items [V h i out]
  (if (>= i (.-length h))
    (js/Promise.resolve out)
    (.then (-resolve-hiccup V (vs.core/aget h i))
           (fn [item] (.push out item) (-resolve-items V h (+ i 1) out)))))

(defn- -resolve-hiccup
  "Await any promises inside a hiccup tree (arrays); Refs and primitives pass through."
  [V h0]
  (.then (js/Promise.resolve h0)
         (fn [h]
           (if (or (nil? h) (-str? h) (js/Object.is (js/typeof h) "number") (js/Object.is (js/typeof h) "boolean"))
             h
             (if ((vs.core/aget V "isRef") h)
               h
               (if (not (js/Array.isArray h))
                 h
                 (-resolve-items V h 0 (js/Array.of))))))))

(defn- -state-loc
  "The transportable handle of the state Ref: {pageCIDHex offset}, or nil."
  [ctx]
  (let [V (vs.core/aget ctx "V")
        stateRef ((vs.core/aget V "deref") (vs.core/aget ctx "appState"))
        ba (if stateRef (vs.core/aget stateRef "off") nil)
        entry (if ba (vs.core/aget ba "entry") nil)]
    (if (and entry (-str? (vs.core/aget entry "pageCIDHex")))
      (js-obj "pageCIDHex" (vs.core/aget entry "pageCIDHex") "offset" (long (vs.core/aget ba "offset")))
      nil)))

(defn- -render-core!
  "Render through the core worker: it returns wood hiccup Replicant applies here."
  [ctx stateLoc t0]
  (.then ((vs.core/aget (vs.core/aget ctx "coreWorker") "render") stateLoc)
         (fn [result]
           (let [t3 (-now)]
             (when js/globalThis.__replicantProf (.reset js/globalThis.__replicantProf))
             ((vs.core/aget ctx "render") (vs.core/aget ctx "appEl") (vs.core/aget result "hiccup"))
             (let [t4 (-now)
                   s (let [x (vs.core/aget result "stats")] (if x x (js-obj)))]
               (js/console.log (.concat "[prof:render] (core) rootView=" (js/String (vs.core/aget s "rootViewMs"))
                                        "ms wood=" (js/String (vs.core/aget s "woodMs"))
                                        "ms DOM=" (-fixed0 (- t4 t3)) "ms total=" (-fixed0 (- t4 t0)) "ms"))
               (-bump-stats! (vs.core/aget ctx "statsCore")
                             (+ (+ (long (or (vs.core/aget s "rootViewMs") 0)) (long (or (vs.core/aget s "woodMs") 0))) (long (or (vs.core/aget s "derefMs") 0))))
               true)))))

(defn- -render-main!
  "Render on the main thread: rootView over the state, resolve, apply."
  [ctx t0]
  (let [V (vs.core/aget ctx "V")
        state ((vs.core/aget V "deref") (vs.core/aget ctx "appState"))
        t1 (-now)
        h0 ((vs.core/aget ctx "rootView") state)
        t2 (-now)]
    (.then (-resolve-hiccup V h0)
           (fn [hiccup]
             (let [t3 (-now)]
               (when js/globalThis.__replicantProf (.reset js/globalThis.__replicantProf))
               ((vs.core/aget ctx "render") (vs.core/aget ctx "appEl") hiccup)
               (let [t4 (-now)
                     rp (if js/globalThis.__replicantProf (.get js/globalThis.__replicantProf) (js-obj))
                     cnt (-or-zero (vs.core/aget rp "count"))
                     tm  (-or-zero (vs.core/aget rp "time"))]
                 (js/console.log (.concat "[prof:render] rootView: " (-fixed0 (- t2 t1)) "ms, resolve: " (-fixed0 (- t3 t2))
                                          "ms, DOM: " (-fixed0 (- t4 t3)) "ms, total: " (-fixed0 (- t4 t0))
                                          "ms, clj2js: " (js/String cnt) "/" (-fixed0 tm) "ms"))
                 (-bump-stats! (vs.core/aget ctx "statsMain") (- t4 t0))
                 nil))))))

(defn- -render-once [ctx t0]
  (if (vs.core/aget ctx "coreWorker")
    (do ;; main flushes its dirty L1 pages to shared L2 before the worker reads state
        (-flush-dirty! (vs.core/aget ctx "V"))
        (let [stateLoc (-state-loc ctx)]
          (if stateLoc
            (.catch (-render-core! ctx stateLoc t0)
                    (fn [e]
                      ;; core render failed — main-thread rootView this tick
                      (js/console.warn "[Veil] core render failed, falling back to main:" (.-message e))
                      (-render-main! ctx t0)))
            (-render-main! ctx t0))))
    (-render-main! ctx t0)))

(defn- -log-render-error! [e]
  (js/console.error "[Veil] render error:" (.-message e) "\n" (.-stack e)))

(defn- -render-start
  "Start a render: a throw before the first await is logged synchronously
   (as an async fn's try/catch would), a later rejection through the chain."
  [ctx t0]
  (try (-render-once ctx t0)
       (catch :default e (-log-render-error! e) (js/Promise.resolve nil))))

(defn- -render-app!
  "The render pipeline: one render at a time; a render requested while
   one runs is coalesced into the next animation frame."
  [ctx]
  (if (vs.core/aget ctx "rendering")
    (do (vs.core/aset ctx "renderPending" true) (js/Promise.resolve nil))
    (do (vs.core/aset ctx "rendering" true)
        (let [t0 (-now)]
          (.finally (.catch (-render-start ctx t0) (fn [e] (-log-render-error! e)))
                    (fn []
                      (vs.core/aset ctx "rendering" false)
                      (-publish-stats! ctx)
                      (when (vs.core/aget ctx "renderPending")
                        (vs.core/aset ctx "renderPending" false)
                        (js/requestAnimationFrame (fn [] (-render-app! ctx))))
                      nil))))))

(defn- -wire-render! [ctx]
  (-init-stats! ctx)
  ;; re-render on every state change
  ((vs.core/aget (vs.core/aget ctx "V") "addWatch") (vs.core/aget ctx "appState") ":render" (fn [] (js/requestAnimationFrame (fn [] (-render-app! ctx)))))
  (js/console.log "[Veil] initial render...")
  (-render-app! ctx)
  (js/console.log "[Veil] render complete")
  nil)

;; ── DOM caret + selection mechanics ──────────────────────────────
;; State fields: :doc (the document), :cursor (caret offset, the head of
;; the selection), :selection-anchor (the anchor, or nil when collapsed).

(defn- -line-el-of
  "The enclosing [data-line] element of a DOM node, or nil."
  [node]
  (let [el0 (if (js/Object.is (.-nodeType node) 1) node (.-parentNode node))]
    (loop [el el0]
      (if (and el (not (and (.-dataset el) (.-line (.-dataset el)))))
        (recur (.-parentNode el))
        el))))

(defn- -dom-pos->doc-offset
  "DOM (node, offset) → doc char offset: the enclosing line's number plus
   the text before the node within that line. nil outside a line."
  [appEl node offset doc]
  (if (nil? node)
    nil
    (let [el (-line-el-of node)]
      (if (nil? el)
        nil
        (let [lineNum (js/parseInt (.-line (.-dataset el)) 10)]
          (if (not (js/Number.isFinite lineNum))
            nil
            (let [walker (js/document.createTreeWalker el js/NodeFilter.SHOW_TEXT)
                  col (loop [col 0]
                        (let [cur (.nextNode walker)]
                          (if (nil? cur)
                            col
                            (if (or (js/Object.is cur node)
                                    (and (js/Object.is (.-nodeType node) 1) (.contains node cur)))
                              (+ col offset)
                              (let [t (-or-str (.-nodeValue cur))]
                                (recur (+ col (if (js/Object.is t ZWSP) 0 (.-length t)))))))))]
              (tb/docOffsetFromLineCol doc lineNum col))))))))

(defn- -doc-offset->dom-pos
  "Doc char offset → {node offset} inside the rendered line, or nil."
  [appEl pos doc]
  (let [lc (tb/lineColFromDocOffset doc pos)
        line (vs.core/aget lc "line")
        col  (vs.core/aget lc "col")
        lineEl (.querySelector appEl (.concat "[data-line=\"" (js/String line) "\"]"))]
    (if (nil? lineEl)
      nil
      (let [walker (js/document.createTreeWalker lineEl js/NodeFilter.SHOW_TEXT)]
        (loop [consumed 0 last nil]
          (let [cur (.nextNode walker)]
            (if (nil? cur)
              (if last
                (js-obj "node" last "offset" (.-length (-or-str (.-nodeValue last))))
                (js-obj "node" lineEl "offset" 0))
              (let [t (-or-str (.-nodeValue cur))]
                (if (js/Object.is t ZWSP)
                  (recur consumed cur)
                  (if (>= (+ consumed (.-length t)) col)
                    (js-obj "node" cur "offset" (- col consumed))
                    (recur (+ consumed (.-length t)) cur)))))))))))

(defn- -restore-caret!
  "Put the DOM selection where the state says the caret / selection is."
  [appEl V state]
  (let [doc    (-or-str ((vs.core/aget V "get") state ":doc"))
        cursor (-or-zero ((vs.core/aget V "get") state ":cursor"))
        anchor ((vs.core/aget V "get") state ":selection-anchor")
        cur    (-doc-offset->dom-pos appEl cursor doc)]
    (when cur
      (let [sel (js/window.getSelection) range (js/document.createRange)]
        (if (and (not (nil? anchor)) (not (js/Object.is anchor cursor)))
          (let [anc (-doc-offset->dom-pos appEl anchor doc)]
            (when anc
              (.removeAllRanges sel)
              ;; earlier offset → start, later → end
              (if (< anchor cursor)
                (do (.setStart range (vs.core/aget anc "node") (vs.core/aget anc "offset"))
                    (.setEnd range (vs.core/aget cur "node") (vs.core/aget cur "offset")))
                (do (.setStart range (vs.core/aget cur "node") (vs.core/aget cur "offset"))
                    (.setEnd range (vs.core/aget anc "node") (vs.core/aget anc "offset"))))
              (.addRange sel range)
              ;; direction anchor→cursor for the shift+arrow UX (best-effort)
              (try (do (.removeAllRanges sel)
                       (.setBaseAndExtent sel (vs.core/aget anc "node") (vs.core/aget anc "offset") (vs.core/aget cur "node") (vs.core/aget cur "offset")))
                   (catch :default _ nil))))
          (do (.setStart range (vs.core/aget cur "node") (vs.core/aget cur "offset"))
              (.collapse range true)
              (.removeAllRanges sel)
              (.addRange sel range)))
        nil))))

;; ── hover + go-to-def ────────────────────────────────────────────

(defn- -token-text-at
  "The hoverable symbol text of the nearest enclosing SPAN, or nil."
  [node]
  (let [el1 (loop [el node] (if (and el (not (js/Object.is (.-nodeType el) 1))) (recur (.-parentNode el)) el))
        el2 (loop [el el1] (if (and el (not (js/Object.is (.-tagName el) "SPAN"))) (recur (.-parentNode el)) el))]
    (if (nil? el2)
      nil
      (let [r (hoverable-token-text (-or-str (.-className el2)) (-or-str (.-textContent el2)))]
        (if (nil? r) nil r)))))

(defn- -content-el [appEl] (.querySelector appEl "[data-testid=\"content\"]"))

(defn- -on-mouseover [ctx e]
  (let [content (-content-el (vs.core/aget ctx "appEl"))]
    (when (and content (.contains content (.-target e)))
      (let [sym (-token-text-at (.-target e))]
        (when (and sym (not (js/Object.is sym (vs.core/aget ctx "lastSymbol"))))
          (vs.core/aset ctx "lastSymbol" sym)
          (js/clearTimeout (vs.core/aget ctx "hoverTimer"))
          (vs.core/aset ctx "hoverTimer"
                (js/setTimeout (fn [] (-dispatch! "action/hover-show" (js/Array.of sym (+ (.-clientX e) 12) (+ (.-clientY e) 18))))
                               350))
          nil)))))

(defn- -on-mouseout [ctx e]
  (let [content (-content-el (vs.core/aget ctx "appEl"))]
    (when (and content (not (.contains content (.-relatedTarget e))))
      (js/clearTimeout (vs.core/aget ctx "hoverTimer"))
      (vs.core/aset ctx "lastSymbol" nil)
      (-dispatch! "action/hover-hide" nil))))

(defn- -on-intel-click
  "Alt+click adds a secondary cursor (34.2); Ctrl+click peeks; Alt+Shift+click goes to the definition."
  [ctx e]
  (when (or (.-altKey e) (.-ctrlKey e) (.-metaKey e))
    (let [appEl (vs.core/aget ctx "appEl") content (-content-el appEl)]
      (when (and content (.contains content (.-target e)))
        (if (and (.-altKey e) (not (.-shiftKey e)) (not (.-ctrlKey e)) (not (.-metaKey e)))
          ;; the browser has already placed the caret: read the click position off the selection
          (let [sel (js/window.getSelection)]
            (when (and sel (> (.-rangeCount sel) 0))
              (let [V2 js/window.__VS_V
                    appState2 js/window.__VS_APPSTATE
                    doc (if V2 (-or-str ((vs.core/aget V2 "get") ((vs.core/aget V2 "deref") appState2) ":doc")) "")
                    pos (-dom-pos->doc-offset appEl (.-focusNode sel) (.-focusOffset sel) doc)]
                (when (not (nil? pos))
                  (.preventDefault e)
                  (-dispatch! "action/cursor-add" pos)))))
          (let [sym (-token-text-at (.-target e))]
            (when sym
              (.preventDefault e)
              (if (and (.-altKey e) (.-shiftKey e))
                (-dispatch! "action/goto-definition" sym)
                (when (or (.-ctrlKey e) (.-metaKey e)) (-dispatch! "action/peek" sym))))))))))

(defn- -setup-code-intelligence! [ctx]
  (let [appEl (vs.core/aget ctx "appEl")]
    (.addEventListener appEl "mouseover" (fn [e] (-on-mouseover ctx e)))
    (.addEventListener appEl "mouseout" (fn [e] (-on-mouseout ctx e)))
    (.addEventListener appEl "click" (fn [e] (-on-intel-click ctx e)))
    nil))

;; ── tokenize cache ───────────────────────────────────────────────
;; The view memoizes tokenize-clj / tokenize-js results keyed by (lang,
;; line-text); LRU-ish via a Map's insertion order, capped at 2k entries.

(defn- -install-token-cache! []
  (let [cache (js/Reflect.construct js/Map (js/Array.of))]
    (vs.core/aset js/window "__veilTokenCacheGet"
          (fn [lang line]
            (let [key (.concat lang NUL line) v (.get cache key)]
              (when (not (nil? v))
                ;; re-insert: move to the newest end
                (.delete cache key)
                (.set cache key v))
              (if v v nil))))
    (vs.core/aset js/window "__veilTokenCachePut"
          (fn [lang line tokens]
            (let [key (.concat lang NUL line)]
              (when (>= (.-size cache) TOKEN-CACHE-MAX)
                (let [first (.-value (.next (.keys cache)))]
                  (when (not (js/Object.is first js/undefined)) (.delete cache first))))
              (.set cache key tokens)
              nil)))
    nil))

;; ── file-tree context menu ───────────────────────────────────────

(defn- -ft-item-of [appEl target]
  (loop [el target]
    (if (and el (not (js/Object.is el appEl)))
      (if (and (.-classList el) (or (.contains (.-classList el) "ft-file") (.contains (.-classList el) "ft-dir")))
        el
        (recur (.-parentElement el)))
      el)))

(defn- -on-contextmenu [ctx e]
  (let [appEl (vs.core/aget ctx "appEl") el (-ft-item-of appEl (.-target e))]
    (when (and el (not (js/Object.is el appEl)))
      (let [ds (.-dataset el)
            path (context-menu-path (if ds (-or-str (.-testid ds)) ""))]
        (when path
          (.preventDefault e)
          (-dispatch! "action/ft-context" (js/Array.of path (.-clientX e) (.-clientY e))))))))

(defn- -setup-context-menu! [ctx]
  (.addEventListener (vs.core/aget ctx "appEl") "contextmenu" (fn [e] (-on-contextmenu ctx e)))
  nil)

;; ── keyboard, selection, clipboard ───────────────────────────────

(defn- -contenteditable [appEl] (.querySelector appEl "[contenteditable]"))

(defn- -sync-selection-from-dom!
  "On every native selectionchange: DOM selection → state (unless we
   caused it ourselves inside -restore-caret!)."
  [ctx]
  (when (not (vs.core/aget ctx "syncing"))
    (let [sel (js/window.getSelection) appEl (vs.core/aget ctx "appEl") V (vs.core/aget ctx "V")]
      (when (and sel (> (.-rangeCount sel) 0))
        (let [c (-contenteditable appEl)]
          (when (and c (.contains c (.-focusNode sel)))
            (let [state ((vs.core/aget V "deref") (vs.core/aget ctx "appState"))
                  doc (-or-str ((vs.core/aget V "get") state ":doc"))
                  cursor (-dom-pos->doc-offset appEl (.-focusNode sel) (.-focusOffset sel) doc)]
              (when (not (nil? cursor))
                (let [anchor0 (-dom-pos->doc-offset appEl (.-anchorNode sel) (.-anchorOffset sel) doc)
                      anchor (if (or (nil? anchor0) (js/Object.is anchor0 cursor)) nil anchor0)]
                  (when (not (selection-same? state cursor anchor))
                    (vs.core/aset ctx "syncing" true)
                    (try ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState") (fn [s] (selection-swap s cursor anchor)))
                         (catch :default _ nil))
                    (vs.core/aset ctx "syncing" false)
                    nil))))))))))

(defn- -edit-for [kind doc cursor anchor e]
  (if (js/Object.is kind "insert")
    (tb/insertText doc cursor anchor
                   (let [d (.-data e)]
                     (if (not (nil? d))
                       d
                       (let [dt (.-dataTransfer e)] (if dt (-or-str (.getData dt "text/plain")) "")))))
    (if (js/Object.is kind "insert-newline")
      (tb/insertText doc cursor anchor "\n")
      (if (js/Object.is kind "delete-backward")
        (tb/deleteBackward doc cursor anchor)
        (if (js/Object.is kind "delete-forward")
          (tb/deleteForward doc cursor anchor)
          (if (js/Object.is kind "delete-word-backward")
            (tb/deleteWordBackward doc cursor anchor)
            (if (js/Object.is kind "delete-word-forward")
              (tb/deleteWordForward doc cursor anchor)
              nil)))))))

(defn- -on-beforeinput
  "Every content-mutating inputType is routed (beforeinput-edit) to a pure
   text-buffer transition; Replicant re-renders and the MutationObserver
   restores the caret."
  [ctx e]
  (let [appEl (vs.core/aget ctx "appEl") V (vs.core/aget ctx "V") c (-contenteditable appEl)]
    (when (and c (.contains c (.-target e)))
      (.preventDefault e)
      (let [kind (beforeinput-edit (.-inputType e))]
        (when kind
          (let [state ((vs.core/aget V "deref") (vs.core/aget ctx "appState"))
                doc (-or-str ((vs.core/aget V "get") state ":doc"))
                cursor (-or-zero ((vs.core/aget V "get") state ":cursor"))
                anchor ((vs.core/aget V "get") state ":selection-anchor")
                next (-edit-for kind doc cursor anchor e)]
            (when next
              ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState")
               (fn [s] (edit-swap s (vs.core/aget next "doc") (vs.core/aget next "cursor") (vs.core/aget next "anchor"))))
              (-render-app! ctx)
              nil)))))))

(defn- -selection-span
  "{doc from to} of the current selection, nil when nothing is selected."
  [V state]
  (let [doc (-or-str ((vs.core/aget V "get") state ":doc"))
        cur (-or-zero ((vs.core/aget V "get") state ":cursor"))
        anchor ((vs.core/aget V "get") state ":selection-anchor")]
    (if (or (nil? anchor) (js/Object.is anchor cur))
      nil
      (js-obj "doc" doc "from" (long (js/Math.min anchor cur)) "to" (long (js/Math.max anchor cur))))))

(defn- -on-copy [ctx e]
  (let [c (-contenteditable (vs.core/aget ctx "appEl")) V (vs.core/aget ctx "V")]
    (when (and c (.contains c (.-target e)))
      (let [sp (-selection-span V ((vs.core/aget V "deref") (vs.core/aget ctx "appState")))]
        (when sp
          (.preventDefault e)
          (.setData (.-clipboardData e) "text/plain" (.slice (vs.core/aget sp "doc") (vs.core/aget sp "from") (vs.core/aget sp "to")))
          nil)))))

(defn- -on-cut [ctx e]
  (let [c (-contenteditable (vs.core/aget ctx "appEl")) V (vs.core/aget ctx "V")]
    (when (and c (.contains c (.-target e)))
      (let [sp (-selection-span V ((vs.core/aget V "deref") (vs.core/aget ctx "appState")))]
        (when sp
          (.preventDefault e)
          (let [doc (vs.core/aget sp "doc") from (vs.core/aget sp "from") to (vs.core/aget sp "to")]
            (.setData (.-clipboardData e) "text/plain" (.slice doc from to))
            (let [newDoc (.concat (.slice doc 0 from) (.slice doc to))]
              ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState") (fn [s] (cut-swap s newDoc from)))
              (-render-app! ctx)
              nil)))))))

(defn- -matches? [ae sel] (-truthy (and ae (.-matches ae) (.matches ae sel))))

(defn- -focus-context [appEl]
  (let [c (-contenteditable appEl) ae js/document.activeElement]
    (js-obj "terminalInput" (-matches? ae "[data-testid=\"terminal-input\"]")
            "searchInput"   (or (-matches? ae "[data-testid=\"search-input\"]") (-matches? ae "[data-testid=\"search-replace-input\"]"))
            "ftPrompt"      (-matches? ae "[data-testid=\"ft-prompt-input\"]")
            "renameInput"   (-matches? ae "[data-testid=\"rename-input\"]")
            "scmMsg"        (-matches? ae "[data-testid=\"scm-msg\"]")
            "editorFocused" (-truthy (and c (or (.contains c ae) (js/Object.is ae c)))))))

(defn- -exec-select-all! [ctx e]
  (let [V (vs.core/aget ctx "V")
        state ((vs.core/aget V "deref") (vs.core/aget ctx "appState"))
        sel (tb/selectAll (-or-str ((vs.core/aget V "get") state ":doc")))]
    (.preventDefault e)
    ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState") (fn [s] (selection-swap s (vs.core/aget sel "cursor") (vs.core/aget sel "anchor"))))
    (-render-app! ctx)
    nil))

(defn- -exec-nav! [ctx d e]
  (let [V (vs.core/aget ctx "V")
        state ((vs.core/aget V "deref") (vs.core/aget ctx "appState"))
        doc (-or-str ((vs.core/aget V "get") state ":doc"))
        cursor (-or-zero ((vs.core/aget V "get") state ":cursor"))
        anchor ((vs.core/aget V "get") state ":selection-anchor")
        moved (tb/moveCursor doc cursor anchor (vs.core/aget d "direction")
                             (js-obj "extend" (-truthy (vs.core/aget d "extend")) "byWord" (-truthy (vs.core/aget d "byWord"))))]
    (when moved
      (.preventDefault e)
      ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState") (fn [s] (move-swap s (vs.core/aget moved "cursor") (vs.core/aget moved "anchor"))))
      ;; the :render watch already schedules a render via rAF — no explicit
      ;; call here (halves the per-keystroke render cost)
      nil)))

(defn- -exec-decision! [ctx d e]
  (let [kind (vs.core/aget d "kind")]
    (if (js/Object.is kind "dispatch")
      (do (.preventDefault e)
          (-dispatch! (vs.core/aget d "action") (let [a (vs.core/aget d "arg")] (if (nil? a) nil a)))
          nil)
      (if (js/Object.is kind "save")
        (do (.preventDefault e) (-save-file! ctx) nil)
        (if (js/Object.is kind "select-all")
          (-exec-select-all! ctx e)
          (if (js/Object.is kind "nav")
            (-exec-nav! ctx d e)
            nil))))))

(defn- -on-keydown
  "The shortcut router is keydown-decision; this snapshots the event
   fields + the focus context, asks for a decision and executes it."
  [ctx e]
  (let [appEl (vs.core/aget ctx "appEl") V (vs.core/aget ctx "V")
        d (keydown-decision (js-obj "key" (.-key e) "ctrl" (-truthy (.-ctrlKey e)) "shift" (-truthy (.-shiftKey e))
                                    "alt" (-truthy (.-altKey e)) "meta" (-truthy (.-metaKey e)))
                            (-focus-context appEl)
                            ((vs.core/aget V "deref") (vs.core/aget ctx "appState")))]
    (when d
      ;; any keypress hides the hover tooltip
      (when (vs.core/aget d "hoverHide") (-dispatch! "action/hover-hide" nil))
      (when (vs.core/aget d "kind") (-exec-decision! ctx d e))
      nil)))

(defn- -setup-keyboard-handlers! [ctx]
  (let [appEl (vs.core/aget ctx "appEl") V (vs.core/aget ctx "V") content (-contenteditable appEl)]
    ;; mark content as wired (for tests); re-mark + restore the caret after re-renders
    (when content (vs.core/aset content "_veilWired" true))
    (.observe (js/Reflect.construct js/MutationObserver
                (js/Array.of (fn []
                               (let [c (-contenteditable appEl)]
                                 (when c
                                   (when (not (vs.core/aget c "_veilWired")) (vs.core/aset c "_veilWired" true))
                                   (try (-restore-caret! appEl V ((vs.core/aget V "deref") (vs.core/aget ctx "appState")))
                                        (catch :default _ nil))
                                   nil)))))
              appEl (js-obj "childList" true "subtree" true))
    (js/document.addEventListener "selectionchange" (fn [] (-sync-selection-from-dom! ctx)))
    (.addEventListener appEl "beforeinput" (fn [e] (-on-beforeinput ctx e)))
    (.addEventListener appEl "copy" (fn [e] (-on-copy ctx e)))
    (.addEventListener appEl "cut" (fn [e] (-on-cut ctx e)))
    (js/document.addEventListener "keydown" (fn [e] (-on-keydown ctx e)))
    nil))

;; ── the terminal (PTY) ───────────────────────────────────────────

(defn- -raw-input-active? []
  (let [ae js/document.activeElement]
    (-truthy (and ae (.-matches ae) (.matches ae "[data-testid=\"terminal-raw-input\"]")))))

(defn- -on-raw-keydown
  "Raw-mode textarea focused: every key becomes a PTY byte sequence (key->bytes)."
  [e]
  (when (-raw-input-active?)
    (let [ae js/document.activeElement
          bytes (key->bytes (js-obj "key" (.-key e) "ctrl" (-truthy (.-ctrlKey e)) "shift" (-truthy (.-shiftKey e))
                                    "alt" (-truthy (.-altKey e)) "meta" (-truthy (.-metaKey e))))]
      (when (not (nil? bytes))
        (.preventDefault e)
        ;; keep the textarea empty
        (vs.core/aset ae "value" "")
        (-dispatch! "action/terminal-send-raw" bytes)))))

(defn- -on-raw-paste
  "Ctrl+V pastes clipboard text as raw PTY input."
  [e]
  (when (-raw-input-active?)
    (.preventDefault e)
    (let [ae js/document.activeElement
          cd (.-clipboardData e)
          text (if cd (-or-str (.getData cd "text/plain")) "")]
      (vs.core/aset ae "value" "")
      (when (not (js/Object.is text "")) (-dispatch! "action/terminal-send-raw" text)))))

(defn- -measure-resize!
  "Approximate (cols, rows) from the terminal pane's client size and a
   probed char cell; dispatch only when the size changed."
  [ctx]
  (let [pane (js/document.querySelector "[data-testid=\"terminal-stream\"]")]
    (when pane
      (let [probe (js/document.createElement "span")]
        (vs.core/aset probe "textContent" "x")
        (vs.core/aset (.-style probe) "visibility" "hidden")
        (.appendChild pane probe)
        (let [rect (.getBoundingClientRect probe)
              cw (let [w (.-width rect)] (if (js/Object.is w 0) 7 w))
              ch (let [h (.-height rect)] (if (js/Object.is h 0) 16 h))]
          (.removeChild pane probe)
          (let [size (terminal-size (.-clientWidth pane) (.-clientHeight pane) cw ch)
                last (vs.core/aget ctx "lastResize")]
            (when (not (and (js/Object.is (vs.core/aget size "cols") (vs.core/aget last "cols"))
                            (js/Object.is (vs.core/aget size "rows") (vs.core/aget last "rows"))))
              (vs.core/aset ctx "lastResize" (js-obj "cols" (vs.core/aget size "cols") "rows" (vs.core/aget size "rows")))
              (-dispatch! "action/terminal-resize" (js/Array.of (vs.core/aget size "cols") (vs.core/aget size "rows"))))
            nil))))))

(defn- -maybe-resize!
  "Debounced (stty is line-based)."
  [ctx]
  (js/clearTimeout (vs.core/aget ctx "resizeTimer"))
  (vs.core/aset ctx "resizeTimer" (js/setTimeout (fn [] (-measure-resize! ctx)) 250))
  nil)

(defn- -term-attach!
  "window.__veilTermAttach: open an EventSource on the PTY session's
   stream, route messages to action/terminal-append, close on end."
  [ctx id]
  (let [prev (vs.core/aget ctx "termES")]
    (when prev (try (.close prev) (catch :default _ nil)))
    (let [es (js/Reflect.construct js/EventSource (js/Array.of (.concat "/api/term/" id "/stream")))]
      (vs.core/aset ctx "termES" es)
      (vs.core/aset es "onmessage" (fn [ev] (-dispatch! "action/terminal-append" (.concat (.-data ev) "\n"))))
      (.addEventListener es "end"
                         (fn []
                           (try (.close es) (catch :default _ nil))
                           (when (js/Object.is (vs.core/aget ctx "termES") es) (vs.core/aset ctx "termES" nil))
                           (-dispatch! "action/terminal-append" "\n[session ended]\n")))
      ;; auto-reconnect by the browser
      (vs.core/aset es "onerror" (fn [] nil))
      nil)))

(defn- -setup-terminal! [ctx]
  (js/document.addEventListener "keydown" (fn [e] (-on-raw-keydown e)))
  (js/document.addEventListener "paste" (fn [e] (-on-raw-paste e)))
  (js/window.addEventListener "resize" (fn [] (-maybe-resize! ctx)))
  ;; run once the first time the terminal paints
  (.observe (js/Reflect.construct js/MutationObserver
              (js/Array.of (fn [] (when (js/document.querySelector "[data-testid=\"terminal-stream\"]") (-maybe-resize! ctx)))))
            js/document.body (js-obj "childList" true "subtree" true))
  (vs.core/aset js/window "__veilTermAttach" (fn [id] (-term-attach! ctx id)))
  nil)

;; ── the peer surface for tests and external tools ────────────────

(defn- -eve->js
  "Eve state → JS with ':'-prefixed keys (the old peer protocol's shape)."
  [V eveState]
  (let [js ((vs.core/aget V "clj__GT_js") eveState)]
    (if (or (not (js/Object.is (js/typeof js) "object")) (nil? js) (js/Array.isArray js))
      js
      (let [out (js-obj) ks (js/Object.keys js)]
        (loop [i 0]
          (when (< i (.-length ks))
            (let [k (vs.core/aget ks i)] (vs.core/aset out (.concat ":" k) (vs.core/aget js k)))
            (recur (+ i 1))))
        out))))

(defn- -peer-swap! [ctx f]
  (let [V (vs.core/aget ctx "V")]
    ((vs.core/aget V "swap_BANG_") (vs.core/aget ctx "appState")
     (fn [eveState]
       (let [newState (f (-eve->js V eveState))
             bare (js-obj)
             ks (js/Object.keys newState)]
         ;; strip the ':' prefix back off for js->clj
         (loop [i 0]
           (when (< i (.-length ks))
             (let [k (vs.core/aget ks i)] (vs.core/aset bare (if (.startsWith k ":") (.slice k 1) k) (vs.core/aget newState k)))
             (recur (+ i 1))))
         ((vs.core/aget V "js__GT_clj") bare))))
    (-render-app! ctx)
    nil))

(defn- -expose-peer! [ctx]
  (let [V (vs.core/aget ctx "V")]
    (vs.core/aset js/window "__VS_PEER"
          (js-obj "deref" (fn [] (-eve->js V ((vs.core/aget V "deref") (vs.core/aget ctx "appState"))))
                  "swap"  (fn [f] (-peer-swap! ctx f))))
    nil))

;; ── the entry ────────────────────────────────────────────────────

(defn run!
  "The browser boot after the runtime, the loader and veil.app are up.
   pf = {V $ loader init cst}: the core surface, the page's runtime, the
   browser loader, window.__VEIL_INIT and the cst fns
   {cstType cstRaw cstLine cstChildren cstChildIter}. Installs the
   platform, composes the initial app state, spawns the core worker,
   wires Nexus + Replicant and the render pipeline, attaches the DOM
   handlers and the terminal, exposes the window surface, and reports
   the boot done."
  [pf]
  (let [ctx (-make-ctx pf)]
    (-install-platform! ctx)
    (-make-app-state! ctx)
    (-spawn-core! ctx)
    (-wire-nexus! ctx)
    (-wire-render! ctx)
    (-setup-keyboard-handlers! ctx)
    (-setup-code-intelligence! ctx)
    (-install-token-cache!)
    (-setup-context-menu! ctx)
    (-setup-terminal! ctx)
    (-expose-peer! ctx)
    (js/console.log "[Veil] Editor booted successfully via vs")
    (-progress! "ready" 100)
    (try (when js/window.__veilBootDone (js/window.__veilBootDone)) (catch :default _ nil))
    nil))
