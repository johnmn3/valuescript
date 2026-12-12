(ns veil.app.page
  "Veil in the vs.dom page (CLJSJ Phase 5, docs/cljs-compat/design.md §9): src/veil/app.vs, compiled as written in the
   CLJS dialect, running in the browser host's page (vs/term/hosts/browser/dom.html — the page's DOM through the vs.dom
   bridge) instead of the retired JavaScript runtime. This file is the boot that runtime's boot.vs was, for the new
   stack, and nothing of the app is rewritten:
   - the app state is an atom with the app's own keys (\":doc\" \":cursor\" … — the old runtime's js->clj shape), loaded
     from serve.py's /api/init (the project file's text and the project's files);
   - root-view is rendered by vs.replicant into #app after every change of the state;
   - events are the app's data: replicant's dispatch hands each [\"action/…\" args] (an :event/target.value argument
     read from the event, as the old boot did) to vs.nexus with the app's nexus-config, whose system is the store fn
     the app's effects call ((store) reads, (store f) swaps);
   - the caret is the browser's: a click, the arrows, Home/End, Shift- and drag-selection move it natively, and a
     selectionchange reads it back as the app's \":cursor\" and \":selection-anchor\" (a drag's once, at the mouse
     button's release); after a render that changed the document or the cursor, the caret is put back where the
     state says;
   - typing in the editor: beforeinput on the contenteditable, prevented page-side (declared to vs.dom ahead, as a
     worker cannot prevent in time), edits the document over the selection it reads at that moment (typing replaces
     the selection, Backspace/Delete remove it, Ctrl+V/Ctrl+X paste and cut through the system clipboard);
     Ctrl+Z / Ctrl+Shift+Z (Ctrl+Y) walk the page's per-file history, a typed word or a run of Backspaces one step;
     Tab inserts two spaces; Ctrl+S is the app's \"action/save\", whose effect POSTs /api/save to serve.py.
   veil.app's get-cst-line-tokens — the host lookup the old boot installed into the namespace (CST tokens from the
   core worker) — is defined below in veil.app: no CST tokens here, so the editor highlights by its own tokenizer."
  (:require [veil.app :as app]
            [vs.replicant :as r]
            [vs.nexus :as nx]
            [vs.memstat :as mem]))

(ns veil.app)

(defn get-cst-line-tokens
  "the CST tokens of line `line-num` of `file-path` for veil.app's editor-line: none on this page (the old boot looked
   them up in its core worker's parse cache)"
  [file-path line-num]
  nil)

(ns veil.app.page
  (:require [veil.app :as app]
            [vs.replicant :as r]
            [vs.nexus :as nx]
            [vs.memstat :as mem]))

(def state
  (atom {":doc" "" ":original-doc" "" ":file" nil ":root" "veil" ":cursor" 0 ":dirty" false ":file-tree" []
         ":sidebar-open" true ":sidebar-expanded" {} ":tabs" [] ":active-tab" 0}))

(declare render!)

(defn store
  "the app's system: (store) the state, (store f) the state swapped through f, rendering after every change.
   The render used to be an add-watch on the atom — but a watch makes prog-h-state-commit hand old/new to the
   watch and skip the old version's retire entirely (the watch might keep `old`), so every keystroke's state
   versions accumulated in the guest with no collector. Rendering here keeps the same observable behavior
   (render after every state change) and lets the retire reclaim the old version."
  ([] @state)
  ([f] (let [old @state
             nv (swap! state f)]
         (when (not= old nv) (render!))
         nv)))

(defn el [id] (.getElementById js/document id))
(def app-el (el "app"))

(declare wire-editor! -editor mem-end! -history)

;; ── memory instrumentation: mem=1 in the page's address ─────────────────────────────────────────────────────────────
;; Every event the page handles then prints one line, `VEIL-MEM {json}`: the memory banks after it
;; (vs.memstat/snapshot — the slab's pages and claimed regions, the sixteen size classes, class 15, the retire
;; counters, the hold ledger, the allocator) and what each phase of the event allocated and freed, class by class
;; (vs.memstat/lap!): deliver (from the last event's end to this listener: the host's message, vs.dom's event object),
;; handler (the listener's own work), view (veil.app/root-view), render (vs.replicant's reconcile and its DOM ops),
;; caret (wire-editor!: the selection put back). meter is the previous line's own cost (its snapshot, JSON and print).
;; vs.dom's tables, replicant's and the page's ride along. test/veil/veil_mem_probe.pw.mjs drives a session through
;; these lines and reports which banks grow and which one fills. Without mem=1 every hook is one `when`.
(def mem? (clojure.string/includes? (str (.-href js/location)) "mem=1"))
(def -mem (atom {:n 0 :ph {}}))

(defn mem-lap!
  "with mem=1: what was allocated and freed since the last lap, added to the current event's `phase`"
  [phase]
  (when mem? (let [d (mem/lap!)] (swap! -mem update-in [:ph phase] mem/add-laps d))))

(defn metered
  "listener f, with mem=1, as one event of kind `ev`: its delivery lapped on entry, its line printed on exit"
  [ev f]
  (if mem?
    (fn [& args] (mem-lap! "deliver") (swap! -mem assoc :ev ev) (apply f args) (mem-end!))
    f))

(defn render! []
  (mem-lap! "handler")
  (let [h (app/root-view @state)]
    (mem-lap! "view")
    (r/render app-el h)
    (mem-lap! "render")
    (wire-editor!)
    (mem-lap! "caret")))

(defn event-value [event-data]
  (let [e (:replicant/dom-event event-data)
        t (when e (.-target e))]
    (if t (or (.-value t) "") "")))

(defn event-target-data [event-data attr]
  "the event target's data-* attribute (e.g. :event/target.data-line reads data-line), as a number when numeric"
  (let [e (:replicant/dom-event event-data)
        t (when e (.-target e))
        ds (when t (.-dataset t))
        v (when ds (aget ds attr))]
    (if v (js/parseInt v 10) nil)))

(defn substitute
  "an action's :event/target.value argument as the event's target value (the old boot's -substitute-arg);
   :event/target.data-line as the target's data-line attribute (minimap click delegation)"
  [event-data action]
  (mapv (fn [a] (cond (or (= a :event/target.value) (= a "event/target.value")) (event-value event-data)
                      (or (= a :event/target.data-line) (= a "event/target.data-line"))
                      (event-target-data event-data "line")
                      :else a))
        action))

(defn action-list
  "replicant's handler data as nexus actions: one [\"action/…\" args] or a collection of them"
  [handler-data]
  (if (or (string? (first handler-data)) (keyword? (first handler-data))) [handler-data] (vec handler-data)))

(defn dispatch! [event-data actions]
  (nx/dispatch app/nexus-config store event-data (mapv (fn [a] (substitute event-data a)) actions)))

(r/set-dispatch! (metered "action" (fn [event-data handler-data] (dispatch! event-data (action-list handler-data)))))

;; no add-watch: store renders after every change itself (see its docstring) —
;; a :render watch would defeat the old version's retire on every swap.

;; the app's stylesheet (serve.py --css)
(let [link (.createElement js/document "link")]
  (.setAttribute link "rel" "stylesheet")
  (.setAttribute link "href" "app.css")
  (.appendChild (.-head js/document) link))

;; ── the caret and the selection ─────────────────────────────────────────────────────────────────────────────────────
;; Document offsets are the app's (veil.app's insert-text counts the same units). The rendered lines are the content
;; element's [data-testid=line-N] divs (data-line N, 1-based, under one keyed wrapper each); a line's text is its text
;; nodes in order, the zero-width space an empty line holds not counted (its overlay spans hold none). The page reads
;; the vs.dom mirror (vs.dom/node: kind, text, parent, children), so no lookup crosses to the page.
(def zwsp "\u200b")

;; The document and the mirror's text are UTF-8 (this dialect's strings are bytes); a DOM offset into a text node is
;; in UTF-16 units. A character's lead byte says how many units it takes: an astral one 2, every other 1.
(defn u16-units
  "the UTF-16 length of the character whose UTF-8 lead byte is b (0 for a continuation byte)"
  [b]
  (cond (< b 128) 1 (< b 192) 0 (< b 240) 1 :else 2))

(defn u16->byte
  "the byte offset in s of UTF-16 offset `units` (a character is never cut)"
  [s units]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 k 0]
      (if (>= i n)
        n
        (let [w (u16-units (.charCodeAt s i))]
          (if (> (+ k w) units) i (recur (inc i) (+ k w))))))))

(defn byte->u16
  "the UTF-16 offset in s of byte offset `bytes`"
  [s bytes]
  (let [n (min bytes (vs.core/byte-count s))]
    (loop [i 0 k 0] (if (< i n) (recur (inc i) (+ k (u16-units (.charCodeAt s i)))) k))))

(defn char-before
  "the offset of the character that ends at pos"
  [doc pos]
  (loop [p (dec pos)] (if (and (> p 0) (= (u16-units (.charCodeAt doc p)) 0)) (recur (dec p)) p)))

(defn char-after
  "the offset past the character that starts at pos"
  [doc pos]
  (let [n (vs.core/byte-count doc)]
    (loop [p (inc pos)] (if (and (< p n) (= (u16-units (.charCodeAt doc p)) 0)) (recur (inc p)) p))))

(defn line-start
  "the offset of 1-based line `line`'s first character in doc (the doc's length past its last line)"
  [doc line]
  (loop [l 1 i 0]
    (if (= l line)
      i
      (let [j (vs.core/byte-index-of doc "\n" i)]
        (if (nil? j) (vs.core/byte-count doc) (recur (inc l) (inc j)))))))

(defn line-end
  "the offset of the end of the line that starts at `start` (before its newline)"
  [doc start]
  (let [j (vs.core/byte-index-of doc "\n" start)] (if (nil? j) (vs.core/byte-count doc) j)))

(defn line-col
  "[1-based line, column] of offset pos"
  [doc pos]
  (loop [l 1 i 0]
    (let [j (vs.core/byte-index-of doc "\n" i)]
      (if (or (nil? j) (>= j pos)) [l (- pos i)] (recur (inc l) (inc j))))))

(defn text-len
  "the text a mirror subtree renders, the zero-width space not counted"
  [id]
  (let [n (vs.dom/node id)]
    (if (= (get n :kind) :text)
      (let [t (get n :text)] (if (= t zwsp) 0 (vs.core/byte-count t)))
      (reduce (fn [acc c] (+ acc (text-len c))) 0 (get n :children)))))

(defn line-el-of
  "[id line-number] of the rendered line holding mirror node `id`, or nil (a node outside the editor's lines)"
  [id]
  (loop [k id]
    (if (nil? k)
      nil
      (let [n (vs.dom/node k)
            t (when (= (get n :kind) :element) (vs.dom/get-attr (vs.dom/handle k) "data-testid"))]
        (if (and t (clojure.string/starts-with? t "line-"))
          [k (js/parseInt (str (vs.dom/get-attr (vs.dom/handle k) "data-line")) 10)]
          (recur (get n :parent)))))))

(defn col-of
  "the column of DOM position (node `id`, `offset`) inside line element `lid`: the text before it"
  [lid id offset]
  (let [path (loop [k id acc ()] (cond (nil? k) nil (= k lid) acc :else (recur (get (vs.dom/node k) :parent) (cons k acc))))
        below (fn [pid upto] (reduce (fn [acc c] (+ acc (text-len c))) 0 (take upto (get (vs.dom/node pid) :children))))]
    (loop [p lid ks path col 0]
      (if (empty? ks)
        (let [n (vs.dom/node p) t (get n :text)]
          (if (= (get n :kind) :text)
            (+ col (if (= t zwsp) 0 (u16->byte t offset)))
            (+ col (below p offset))))
        (let [k (first ks)
              cs (get (vs.dom/node p) :children)
              i (loop [i 0] (if (or (>= i (count cs)) (= (nth cs i) k)) i (recur (inc i))))]
          (recur k (rest ks) (+ col (below p i))))))))

(defn line-of-el
  "the 1-based line rendered line element `lid` shows"
  [lid]
  (js/parseInt (str (vs.dom/get-attr (vs.dom/handle lid) "data-line")) 10))

(defn pos-of
  "the document offset of DOM position (node `id`, `offset`), or nil outside the editor. A position between the
   lines — on the content element (Ctrl+A puts the selection's ends there) or on a line's wrapper — is the start of
   the line after it, or the end of the line it follows."
  [doc id offset]
  (if-let [[lid line] (when id (line-el-of id))]
    (let [start (line-start doc line)]
      (min (+ start (col-of lid id offset)) (line-end doc start)))
    (when-let [cid (when (and id @-editor) (vs.dom/id-of @-editor))]
      (let [wrapper-line (fn [w] (when-let [l (first (get (vs.dom/node w) :children))] (line-of-el l)))]
        (cond
          (= id cid)
            (let [ws (get (vs.dom/node cid) :children) line (when (< offset (count ws)) (wrapper-line (nth ws offset)))]
              (if line (line-start doc line) (vs.core/byte-count doc)))
          (= (get (vs.dom/node id) :parent) cid)
            (when-let [line (wrapper-line id)]
              (let [start (line-start doc line)] (if (= offset 0) start (line-end doc start))))
          :else nil)))))

(defn dom-selection
  "the DOM selection inside the editor's lines as [anchor focus] document offsets, or nil"
  [doc]
  (let [v (vs.dom/query "sel" [])]
    (when (map? v)
      (let [a (pos-of doc (get v "an") (get v "ao"))
            f (pos-of doc (get v "fn") (get v "fo"))]
        (when (and a f) [a f])))))

(defn line-el
  "the mirror id of rendered line `line` (nil when it is not rendered)"
  [line]
  (when-let [cid (when @-editor (vs.dom/id-of @-editor))]
    (some (fn [w] (let [l (first (get (vs.dom/node w) :children))]
                    (when (and l (= line (line-of-el l))) l)))
          (get (vs.dom/node cid) :children))))

(defn dom-at
  "[node-id offset] of document offset pos in the rendered lines, or nil"
  [doc pos]
  (let [[line col] (line-col doc pos)
        lid (line-el line)]
    (when lid
      (loop [ks [lid] consumed 0 last nil]
        (if (empty? ks)
          ;; past the line's last text: its end (before an empty line's zero-width space)
          (if last (let [t (get (vs.dom/node last) :text)] [last (if (= t zwsp) 0 (byte->u16 t (vs.core/byte-count t)))]) [lid 0])
          (let [k (first ks) n (vs.dom/node k)]
            (if (= (get n :kind) :text)
              (let [t (get n :text)]
                (cond (= t zwsp) (recur (rest ks) consumed k)
                      (>= (+ consumed (vs.core/byte-count t)) col) [k (byte->u16 t (- col consumed))]
                      :else (recur (rest ks) (+ consumed (vs.core/byte-count t)) k)))
              (recur (concat (get n :children) (rest ks)) consumed last))))))))

(def -placed (atom nil))   ; [doc anchor cursor] the DOM selection was last set to or read as
(def -pressed (atom false))   ; a mouse button is down in the editor: the selection it makes is read at its release

(defn place-caret!
  "after a render: the DOM selection put where the state's cursor and anchor are, when they (or the document) changed
   since the selection was last set or read"
  []
  (let [s @state doc (get s ":doc") c (or (get s ":cursor") 0) a (get s ":selection-anchor")
        p @-placed]
    (when (and @-editor (not @-pressed) (not (and p (identical? (nth p 0) doc) (= (nth p 1) a) (= (nth p 2) c))))
      (let [f (dom-at doc c) b (if (nil? a) f (dom-at doc a))]
        (when (and f b)
          (vs.dom/op! ["sel" (nth b 0) (nth b 1) (nth f 0) (nth f 1)])
          (reset! -placed [doc a c]))))))

(defn on-selectionchange
  "the DOM selection, when it moved, as the state's cursor and anchor — one render. A drag's selection changes with
   every mouse move: it is read once, at the mouse button's release (a render a move ran the page out of memory)."
  [e]
  (when (and @-editor (not @-pressed))
    (let [s @state doc (get s ":doc") sel (dom-selection doc)]
      (when sel
        (let [[a f] sel anchor (if (= a f) nil a)]
          (reset! -placed [doc anchor f])
          (when (or (not= f (get s ":cursor")) (not= anchor (get s ":selection-anchor")))
            (store (fn [st] (assoc st ":cursor" f ":selection-anchor" anchor)))))))))

;; ── editing ────────────────────────────────────────────────────────────────────────────────────────────────────────
(def -history (atom {}))   ; file -> {:undo [[doc cursor] …] :redo […]}, each at most history-cap
(def history-cap 200)

(defn push-undo! [file doc cursor]
  (swap! -history update file
         (fn [h] (let [u (conj (or (:undo h) []) [doc cursor])]
                   {:undo (if (> (count u) history-cap) (subvec u 1) u) :redo []}))))

(defn set-doc! [doc cursor]
  (store (fn [s] (assoc s ":doc" doc ":cursor" cursor ":selection-anchor" nil
                        ":dirty" (not= doc (get s ":original-doc"))))))

(def -run (atom nil))   ; [kind doc cursor blank?] the last typed character or Backspace/Delete left

(defn joins-run?
  "true when edit [from to text] of kind (:type, :back, :fwd) continues the run the last edit left in document doc:
   the same kind, nothing between them, at its cursor — a typed space after a word starts a new run"
  [kind doc from to text]
  (let [r @-run]
    (and kind r (= (nth r 0) kind) (identical? (nth r 1) doc)
         (case kind
           :type (and (= from to (nth r 2)) (not (and (clojure.string/blank? text) (not (nth r 3)))))
           :back (= to (nth r 2))
           :fwd (= from (nth r 2))
           false))))

(defn apply-edit!
  "replaces [from, to) of the document with text — one swap, one render, as veil.app's action/insert-text — and
   records the document before it in the file's history: one undo step for a run of typed characters (a word and
   the space before it) or of Backspaces or Deletes, `kind` :type, :back or :fwd; one for any other edit"
  ([from to text] (apply-edit! from to text nil))
  ([from to text kind]
   (let [s @state doc (or (get s ":doc") "")
         nd (str (vs.core/byte-subs doc 0 from) text (vs.core/byte-subs doc to))
         nc (+ from (vs.core/byte-count text))]
     (when-not (joins-run? kind doc from to text)
       (push-undo! (get s ":file") doc (or (get s ":cursor") 0)))
     (set-doc! nd nc)
     (reset! -run (when kind [kind nd nc (clojure.string/blank? text)])))))

(defn undo! [redo?]
  (let [s @state file (get s ":file") h (get @-history file)
        [from to] (if redo? [:redo :undo] [:undo :redo])
        stack (get h from)]
    (reset! -run nil)
    (when (pos? (count stack))
      (let [[doc cursor] (peek stack)]
        (swap! -history assoc file (assoc h from (pop stack)
                                          to (conj (or (get h to) []) [(get s ":doc") (or (get s ":cursor") 0)])))
        (set-doc! doc cursor)))))

(defn word-char? [ch] (boolean (re-matches #"[A-Za-z0-9_\-?!*+<>=/.:']" ch)))

(defn word-left [doc pos]
  (let [p (loop [p pos] (if (and (> p 0) (not (word-char? (vs.core/byte-subs doc (dec p) p)))) (recur (dec p)) p))]
    (loop [p p] (if (and (> p 0) (word-char? (vs.core/byte-subs doc (dec p) p))) (recur (dec p)) p))))

(defn word-right [doc pos]
  (let [n (vs.core/byte-count doc)
        p (loop [p pos] (if (and (< p n) (not (word-char? (vs.core/byte-subs doc p (inc p))))) (recur (inc p)) p))]
    (loop [p p] (if (and (< p n) (word-char? (vs.core/byte-subs doc p (inc p)))) (recur (inc p)) p))))

(defn clean-text
  "pasted or dropped text as the document holds it: CR LF and a lone CR as LF; no zero-width space (an empty line's,
   carried in by a copy of the editor's own lines)"
  [t]
  ;; nested, not threaded: the builder's -> fuses clojure.string/replace as the transducer clojure.core/replace, and the
  ;; call throws (the macros.vs fix is in the corpus, not yet in the builder —
  ;; vs/test-xfail/reader-analyzer/threading_qualified_heads_test.vs)
  (clojure.string/replace (clojure.string/replace (clojure.string/replace t "\r\n" "\n") "\r" "\n") zwsp ""))

(defn edit-for
  "the [from to text kind] a beforeinput (inputType, data) makes of the document over selection [a f], nil for one
   the editor does not take; kind (apply-edit!'s undo runs) is :type, :back or :fwd for a typed character, a
   Backspace, a Delete"
  [input-type data doc a f]
  (let [lo (min a f) hi (max a f) sel? (not= lo hi) n (vs.core/byte-count doc)]
    (cond
      (= input-type "insertText") (when data [lo hi data :type])
      (or (= input-type "insertReplacementText") (= input-type "insertFromPaste") (= input-type "insertFromDrop"))
        (when data [lo hi (clean-text data)])
      (or (= input-type "insertParagraph") (= input-type "insertLineBreak")) [lo hi "\n"]
      (or (= input-type "deleteByCut") (= input-type "deleteByDrag") (= input-type "deleteContent")) (when sel? [lo hi ""])
      sel? (when (clojure.string/starts-with? input-type "delete") [lo hi ""])
      (= input-type "deleteContentBackward") (when (> f 0) [(char-before doc f) f "" :back])
      (= input-type "deleteContentForward") (when (< f n) [f (char-after doc f) "" :fwd])
      (= input-type "deleteWordBackward") (when (> f 0) [(word-left doc f) f ""])
      (= input-type "deleteWordForward") (when (< f n) [f (word-right doc f) ""])
      :else nil)))

(defn on-beforeinput [e]
  (let [s @state doc (or (get s ":doc") "")
        sel (or (dom-selection doc) [(or (get s ":selection-anchor") (get s ":cursor") 0) (or (get s ":cursor") 0)])
        edit (edit-for (.-inputType e) (.-data e) doc (nth sel 0) (nth sel 1))]
    (when edit (apply-edit! (nth edit 0) (nth edit 1) (nth edit 2) (get edit 3)))))

(def editor-keys ["Ctrl+z" "Ctrl+Z" "Ctrl+y" "Ctrl+Y" "Meta+z" "Meta+Z" "Meta+y" "Meta+Y" "Tab"])

(defn on-editor-keydown
  "Ctrl+Z undo, Ctrl+Shift+Z or Ctrl+Y redo (Cmd on a Mac) — told apart by Shift, not by the key's case: Caps Lock
   makes Ctrl+Z's key \"Z\", and a Shift chord's key can arrive as \"z\"; Tab two spaces"
  [e]
  (reset! -pressed false)   ; a release outside the window never reached the page: a key is the mouse let go
  (let [k (clojure.string/lower-case (or (.-key e) "")) cmd (or (.-ctrlKey e) (.-metaKey e))]
    (cond
      (and cmd (or (= k "y") (and (= k "z") (.-shiftKey e)))) (undo! true)
      (and cmd (= k "z")) (undo! false)
      (and (= k "tab") (not cmd) (not (.-shiftKey e)) (not (.-altKey e)))
        (let [doc (or (get @state ":doc") "") [a f] (or (dom-selection doc) [(get @state ":cursor") (get @state ":cursor")])]
          (apply-edit! (min a f) (max a f) "  "))
      :else nil)))

;; Typing edits the document only from the editor's text. The beforeinput listener, and the cancel the host applies
;; before the program sees the event (vs.dom/prevent-default!), are on the editor's content element: on the app root
;; they caught every input's typing as it bubbled — the sidebar's search box stayed empty and its keys went into the
;; open document at the cursor. The element lives while the editor is shown (replicant keeps it across typing, tabs,
;; the sidebar and its panels — measured), and is made anew after the welcome screen, so it is wired as it appears:
;; one query at that transition, none per keystroke.
(def -editor (atom nil))

(defn editor-shown?
  "true while root-view renders the editor, not the welcome screen (veil.app/root-view's condition)"
  [s]
  (not (and (not (get s ":file")) (pos? (count (or (get s ":file-tree") []))))))

(defn wire-editor! []
  (cond
    (not (editor-shown? @state)) (do (reset! -editor nil) (reset! -placed nil))
    (nil? @-editor) (let [c (.querySelector app-el "[data-testid=\"content\"]")]
                      (when c
                        (vs.dom/prevent-default! c "beforeinput" true)
                        (.addEventListener c "beforeinput" (metered "beforeinput" on-beforeinput))
                        (vs.dom/prevent-default! c "keydown" editor-keys)
                        (.addEventListener c "keydown" (metered "keydown" on-editor-keydown))
                        (.addEventListener c "mousedown" (metered "mousedown" (fn [e] (reset! -pressed true))))
                        (reset! -editor c)
                        (place-caret!)))
    :else (place-caret!)))

(.addEventListener js/document "selectionchange" (metered "selectionchange" on-selectionchange))
(.addEventListener js/document "mouseup"
  (metered "mouseup" (fn [e] (when @-pressed (reset! -pressed false) (on-selectionchange e)))))

(vs.dom/prevent-default! js/document "keydown" ["Ctrl+s" "Meta+s"])
(.addEventListener js/document "keydown"
  (metered "keydown-doc"
    (fn [e]
      (when (and (or (.-ctrlKey e) (.-metaKey e)) (= (.-key e) "s"))
        (dispatch! {:replicant/dom-event e} [["action/save"]])))))

(defn mem-end!
  "with mem=1: the event's last lap, then its VEIL-MEM line (the banks, the phases, the tables), then the line's own
   cost lapped as the next line's meter"
  []
  (mem-lap! "handler")
  (let [m @-mem s @state
        line (mem/json
               (assoc (mem/snapshot)
                      :n (:n m) :ev (:ev m) :ph (:ph m) :meter (:meter m)
                      :block-sizes (when (= 0 (:n m)) (mem/block-sizes))
                      :dom {:nodes (count @vs.dom/-nodes) :listeners (count @vs.dom/-listeners)
                            :requests (count @vs.dom/-requests) :inbox (count @vs.dom/-inbox)
                            :prevent (count @vs.dom/-prevent)}
                      :page {:doc (vs.core/byte-count (or (get s ":doc") "")) :tabs (count (or (get s ":tabs") []))
                             :history (reduce + 0 (map (fn [h] (+ (count (:undo h)) (count (:redo h)))) (vals @-history)))
                             :replicant-roots (count @r/state) :replicant-memories (count @r/memories)}))]
    (println (str "VEIL-MEM " line))
    (reset! -mem {:n (inc (:n m)) :ph {} :meter (mem/lap!)})))

;; ── the start: the project from serve.py, then the first render ──────────────────────────────────────────────────
(render!)

(-> (js/fetch "/api/init")
    (.then (fn [resp] (.json resp)))
    (.then (metered "init" (fn [init]
             (let [m (js->clj init :keywordize-keys true)
                   file (:file m)
                   content (or (:content m) "")]
               (reset! state (assoc @state
                                    ":doc" content ":original-doc" content ":file" file ":root" (or (:root m) "veil")
                                    ":cursor" 0 ":dirty" false ":file-tree" (vec (:fileTree m))
                                    ":tabs" [{:file file :doc content :original-doc content :cursor 0 :scroll 0
                                              :dirty false}]
                                    ":active-tab" 0))
               ;; the :render watch is gone (see store): render the loaded project explicitly
               (render!)
               (println "VEIL-READY" file (vs.core/byte-count content))))))
    (.catch (fn [err] (println "VEIL-INIT-FAILED" (str err)))))

(vs.dom/run!)
