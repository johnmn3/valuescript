(ns vs.dom
  "vs.dom — the guest side of the DOM bridge (CLJSJ Phase 3; docs/cljs-compat/design.md §4, the clean interface
   vs/term/vs-dom.wit). The program owns a shadow of every node it makes — tag, attributes in order, properties,
   children, parent, listeners — and every change it makes is also an op for the page, batched and written as one APC
   frame on fd 1 (ESC _ vsdom SP <json> ESC \\); the page (vs/term/hosts/browser/dom.js) applies each op with its one
   platform call and pushes events and answers back as JSON lines on fd 0. With no page (VS_DOM unset: wasmtime, a
   test) the shadow is the document: nothing is written, layout queries answer zeros, events are dispatched by the
   program itself (dispatch-event!), and the loop ends when nothing is pending.

   Node handles are values {:vs-type \"js.HTMLElement\" :vs-node <id>}: equal handles name the same node. Ids 1-6 are
   the page's own (1 document, 2 window, 3 body, 4 head, 5 documentElement, 6 the mount element); the program's count
   from 17; a node the page made and the program never did (an event's target inside innerHTML) gets a negative id.

   The DOM classes are registered with vs.cljs (js.HTMLElement, js.Text, js.Document, js.Window, js.Event, …) and
   the globals document, window, location, history, requestAnimationFrame, fetch, XMLHttpRequest, Worker,
   EventSource, getComputedStyle, getSelection, localStorage — the DOM a ClojureScript program reaches as globals." {:vs/lang true}
  (:require [vs.cljs :as j]
            [vs.cljs.json :as json]
            [vs.host :as host]
            [js.Promise :as promise]))

;; ── the mode ─────────────────────────────────────────────────────────────────────────────────────────────────────
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  inner-html computed-style request-animation-frame! selection-object)

(def -browser (atom :unknown))
(defn browser?
  "is a page applying the ops (VS_DOM=1 in the environment)?"
  []
  (let [b (deref -browser)]
    (if (= b :unknown)
      (let [v (= "1" (System/getenv "VS_DOM"))] (reset! -browser v) v)
      b)))

;; ── the shadow document ──────────────────────────────────────────────────────────────────────────────────────────
;; a node: {:id :kind (:element :text :comment :document :window :fragment) :tag :ns :attrs [[name value] …]
;;          :props {name value} :style [[prop value] …] :children [id …] :parent id :text "…"}
(def -nodes (atom {}))
(def -next-id (atom 16))
(def -next-host-id (atom 0))

(defn node [id] (get (deref -nodes) id))
(defn- put-node! [n] (swap! -nodes assoc (get n :id) n) n)
(defn- update-node! [id f] (swap! -nodes (fn [m] (let [n (get m id)] (if (nil? n) m (assoc m id (f n)))))))

(defn- blank [id kind tag] {:id id :kind kind :tag tag :ns nil :attrs [] :props {} :style [] :children [] :parent nil
                            :text nil})

(defn- init-document! []
  (when (nil? (node 1))
    (put-node! (blank 1 :document "#document"))
    (put-node! (blank 2 :window "#window"))
    (put-node! (assoc (blank 5 :element "HTML") :children [4 3] :parent 1))
    (put-node! (assoc (blank 4 :element "HEAD") :parent 5))
    (put-node! (assoc (blank 3 :element "BODY") :children [6] :parent 5))
    (put-node! (assoc (blank 6 :element "DIV") :attrs [["id" "app"]] :parent 3))
    (update-node! 1 (fn [d] (assoc d :children [5]))))
  nil)

(defn- class-of-node [n]
  (let [k (get n :kind)]
    (cond (= k :element) "js.HTMLElement" (= k :text) "js.Text" (= k :comment) "js.Comment"
          (= k :document) "js.Document" (= k :window) "js.Window" (= k :fragment) "js.DocumentFragment"
          :else "js.Node")))

(defn handle
  "the handle of node `id` (nil for nil)"
  [id]
  (if (nil? id)
    nil
    (do (init-document!)
        (let [n (node id)]
          (if (nil? n)
            ;; a node the page made: an element as far as the program can tell
            (do (put-node! (blank id :element "DIV")) {:vs-type "js.HTMLElement" :vs-node id})
            {:vs-type (class-of-node n) :vs-node id})))))

(defn id-of
  "the node id of a handle (nil for anything else)"
  [h]
  (if (map? h) (get h :vs-node) nil))

(defn- nid [h]
  (let [i (id-of h)]
    (if (nil? i) (j/throw-type-error! (str "not a Node: " (j/-describe h))) i)))

;; ── the ops (browser mode) ───────────────────────────────────────────────────────────────────────────────────────
(def -batch (atom []))

(defn op!
  "queues one op for the page (a vector [op arg …]); nothing without a page"
  [cmd]
  (when (browser?) (swap! -batch conj cmd))
  nil)

(def -flush-ops-per-frame
  250
  "ops per _vsdom frame. json/write-str is O(n^2) in the frame size (scat) and a compiled page has no collector,
   so one giant frame (e.g. the ops that build a 200-line document) retains gigabytes of intermediate strings and
   aborts the worker (exit 134). 250 ops ≈ 13KB of JSON, the size the V5 probe measured as unobservable.")

(defn flush!
  "writes the queued ops as one frame per -flush-ops-per-frame ops (one fd_write per frame).
   The browser host cuts the output into frames and applies them in order, so splitting a large batch across
   frames is transparent — and keeps every json/write-str call small."
  []
  (let [b (deref -batch)
        n (count b)]
    (when (> n 0)
      (reset! -batch [])
      (loop [i 0]
        (when (< i n)
          (let [j (min n (+ i -flush-ops-per-frame))]
            (print (str "\u001b_vsdom " (json/write-str (subvec b i j)) "\u001b\\"))
            (recur j)))))
    nil))

;; ── making and moving nodes ──────────────────────────────────────────────────────────────────────────────────────
(defn- new-id! [] (swap! -next-id inc))

(defn create-element!
  "a new element of `tag` (namespace uri `ns`, nil for HTML) — its handle"
  [tag ns]
  (init-document!)
  (let [id (new-id!)
        t (if (nil? ns) (clojure.string/upper-case tag) tag)]
    (put-node! (assoc (blank id :element t) :ns ns))
    (op! (if (nil? ns) ["el" id tag] ["el" id tag ns]))
    (handle id)))

(defn create-text!
  [text]
  (init-document!)
  (let [id (new-id!)]
    (put-node! (assoc (blank id :text "#text") :text (j/to-str text)))
    (op! ["tx" id (j/to-str text)])
    (handle id)))

(defn create-comment!
  [text]
  (init-document!)
  (let [id (new-id!)]
    (put-node! (assoc (blank id :comment "#comment") :text (j/to-str text)))
    (op! ["cm" id (j/to-str text)])
    (handle id)))

(defn create-fragment! []
  (init-document!)
  (let [id (new-id!)]
    (put-node! (blank id :fragment "#document-fragment"))
    (op! ["fr" id])
    (handle id)))

(defn- index-in [v x] (loop [i 0] (cond (>= i (count v)) -1 (= (nth v i) x) i :else (recur (inc i)))))
(defn- without [v x] (vec (remove (fn [y] (= y x)) v)))
(defn- insert-at [v i x] (vec (concat (subvec v 0 i) [x] (subvec v i))))

(defn- detach! [cid]
  (let [p (get (node cid) :parent)]
    (when (not (nil? p))
      (update-node! p (fn [pn] (assoc pn :children (without (get pn :children) cid))))
      (update-node! cid (fn [cn] (assoc cn :parent nil))))
    nil))

(defn- child-ids
  "the ids `cid` stands for when inserted: a fragment's children (it empties), else cid itself"
  [cid]
  (let [c (node cid)]
    (if (= (get c :kind) :fragment)
      (let [ks (get c :children)]
        (doseq [k ks] (update-node! k (fn [n] (assoc n :parent nil))))
        (update-node! cid (fn [n] (assoc n :children [])))
        ks)
      [cid])))

(defn- shadow-insert! [pid cid ref]
  (let [ks (child-ids cid)]
    (doseq [k ks]
      (detach! k)
      (update-node! pid (fn [pn] (let [cs (get pn :children)
                                        i (if (nil? ref) -1 (index-in cs ref))]
                                    (assoc pn :children (if (< i 0) (conj cs k) (insert-at cs i k))))))
      (update-node! k (fn [n] (assoc n :parent pid))))))

(defn- forget-node!
  "drops the shadow record of removed node `id`. The remove/replace paths detached nodes but never forgot their
   records — one orphaned record per removed node (a text node per changed token on every keystroke), unbounded.
   Only for nodes that are really gone: moves re-parent through shadow-insert!/detach! and keep their records."
  [id]
  (swap! -nodes dissoc id)
  nil)

(defn append-child!
  [p c]
  (let [pid (nid p) cid (nid c)]
    (shadow-insert! pid cid nil)
    (op! ["ap" pid cid])
    c))

(defn insert-before!
  [p c r]
  (let [pid (nid p) cid (nid c) rid (id-of r)]
    (shadow-insert! pid cid rid)
    (op! (if (nil? rid) ["ap" pid cid] ["ib" pid cid rid]))
    c))

(defn remove-child!
  [p c]
  (let [pid (nid p) cid (nid c)]
    (when (not (= (get (node cid) :parent) pid))
      (throw (j/js-error "js.Error" "NotFoundError: The node to be removed is not a child of this node.")))
    (detach! cid)
    (forget-node! cid)
    (op! ["rc" pid cid])
    c))

(defn replace-child!
  [p nw old]
  (let [pid (nid p) nwid (nid nw) oid (nid old)]
    (shadow-insert! pid nwid oid)
    (detach! oid)
    (forget-node! oid)
    (op! ["rp" pid nwid oid])
    old))

(defn remove-node! [c]
  (let [cid (nid c) p (get (node cid) :parent)]
    (when (not (nil? p)) (detach! cid) (forget-node! cid) (op! ["rc" p cid]))
    nil))

(defn- clear-children! [id]
  (doseq [k (get (node id) :children)]
    (detach! k)
    (forget-node! k)
    (op! ["rc" id k])))

;; ── attributes, properties, style, classes ───────────────────────────────────────────────────────────────────────
(defn get-attr [h nm]
  (let [a (get (node (nid h)) :attrs) i (loop [k 0] (cond (>= k (count a)) -1 (= (nth (nth a k) 0) nm) k :else (recur (inc k))))]
    (if (< i 0) nil (nth (nth a i) 1))))

(defn- put-attr [attrs nm v]
  (let [i (loop [k 0] (cond (>= k (count attrs)) -1 (= (nth (nth attrs k) 0) nm) k :else (recur (inc k))))]
    (if (< i 0) (conj attrs [nm v]) (assoc attrs i [nm v]))))

(declare parse-style style-text)

(defn set-attr!
  ([h nm v] (set-attr! h nm v nil))
  ([h nm v ns]
   (let [id (nid h) s (j/to-str v)]
     (update-node! id (fn [n] (let [n (assoc n :attrs (put-attr (get n :attrs) nm s))]
                                (if (= nm "style") (assoc n :style (parse-style s)) n))))
     (op! (if (nil? ns) ["at" id nm s] ["at" id nm s ns]))
     nil)))

(defn remove-attr! [h nm]
  (let [id (nid h)]
    (update-node! id (fn [n] (let [n (assoc n :attrs (vec (remove (fn [a] (= (nth a 0) nm)) (get n :attrs))))]
                               (if (= nm "style") (assoc n :style []) n))))
    (op! ["ra" id nm])
    nil))

(defn- trim-str [s] (clojure.string/trim s))

(defn parse-style
  "the [prop value] pairs of a style attribute's text"
  [s]
  (vec (keep (fn [decl]
               (let [i (clojure.string/index-of decl ":")]
                 (if (nil? i) nil
                     (let [p (trim-str (subs decl 0 i)) v (trim-str (subs decl (inc i)))]
                       (if (= p "") nil [p v])))))
             (clojure.string/split (j/to-str s) #";"))))

(defn style-text [pairs]
  (clojure.string/join " " (map (fn [pv] (str (nth pv 0) ": " (nth pv 1) ";")) pairs)))

(defn set-style! [h prop v]
  (let [id (nid h)
        v (if (or (nil? v) (= v "")) nil (j/to-str v))]
    (update-node! id (fn [n] (let [st (vec (remove (fn [pv] (= (nth pv 0) prop)) (get n :style)))
                                   st (if (nil? v) st (let [i (loop [k 0] (cond (>= k (count (get n :style))) -1
                                                                                  (= (nth (nth (get n :style) k) 0) prop) k
                                                                                  :else (recur (inc k))))]
                                                        (if (< i 0) (conj st [prop v]) (assoc (get n :style) i [prop v]))))]
                               (assoc n :style st
                                        :attrs (if (= 0 (count st))
                                                 (vec (remove (fn [a] (= (nth a 0) "style")) (get n :attrs)))
                                                 (put-attr (get n :attrs) "style" (style-text st)))))))
    (op! ["st" id prop v])
    nil))

(defn get-style [h prop]
  (let [st (get (node (nid h)) :style)
        hit (first (filter (fn [pv] (= (nth pv 0) prop)) st))]
    (if (nil? hit) "" (nth hit 1))))

(defn- camel->kebab
  "backgroundColor -> background-color (a style property's JavaScript spelling); cssFloat -> float"
  [s]
  (if (= s "cssFloat")
    "float"
    (apply str (map (fn [c] (let [lc (clojure.string/lower-case c)] (if (= c lc) c (str "-" lc)))) (map str (seq s))))))

(defn class-list [h]
  (let [c (get-attr h "class")]
    (if (or (nil? c) (= (trim-str c) "")) [] (vec (remove (fn [x] (= x "")) (clojure.string/split (trim-str c) #"\s+"))))))

(defn- set-classes! [h cs]
  (let [id (nid h)]
    (update-node! id (fn [n] (assoc n :attrs (put-attr (get n :attrs) "class" (clojure.string/join " " cs)))))))

(defn class-add! [h c]
  (let [cs (class-list h)]
    (when (< (index-in cs c) 0) (set-classes! h (conj cs c)))
    (op! ["cl" (nid h) c true])
    nil))

(defn class-remove! [h c]
  (let [cs (class-list h)]
    (when (>= (index-in cs c) 0) (set-classes! h (without cs c)))
    (op! ["cl" (nid h) c false])
    nil))

;; properties that live in the shadow as attributes (and are written as attributes)
(defn- attr-prop [p] (cond (= p "id") "id" (= p "className") "class" (= p "htmlFor") "for" (= p "href") "href"
                           (= p "src") "src" (= p "name") "name" (= p "type") "type" (= p "placeholder") "placeholder"
                           (= p "rel") "rel" (= p "lang") "lang" (= p "dir") "dir" :else nil))

(defn prop-get [h p]
  (let [id (nid h) n (node id) a (attr-prop p)]
    (cond
      (not (nil? a)) (let [v (get-attr h a)] (if (nil? v) "" v))
      (contains? (get n :props) p) (get (get n :props) p)
      (= p "value") ""
      (or (= p "checked") (= p "selected") (= p "disabled")) false
      :else nil)))

(declare set-text-content!)

(defn prop-set! [h p v]
  (let [id (nid h) a (attr-prop p)]
    (cond
      (not (nil? a)) (set-attr! h a v)
      (= p "textContent") (set-text-content! h v)
      ;; innerHTML is the children, parsed: "" (or nil) leaves none and keeps no text, so children appended later read
      ;; back (replicant.dom's first render of an element: (set! (.-innerHTML el) ""), then its nodes. MEASURED before:
      ;; the kept "" answered every later (.-innerHTML el) while the nodes were there — "" for <ul><li>a</li>…</ul>)
      (= p "innerHTML") (let [s (if (nil? v) "" (j/to-str v))]
                          (doseq [k (get (node id) :children)] (detach! k) (forget-node! k))
                          (update-node! id (fn [n] (assoc n :props (if (= s "")
                                                                     (dissoc (get n :props) "innerHTML")
                                                                     (assoc (get n :props) "innerHTML" s)))))
                          (op! ["pr" id "innerHTML" s]))
      :else (do (update-node! id (fn [n] (assoc n :props (assoc (get n :props) p v))))
                (op! ["pr" id p v])))
    v))

;; ── text ─────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn text-content
  "the text of node `id`: a text node's text, an element's descendants' text in order"
  [id]
  (let [n (node id)]
    (cond (or (= (get n :kind) :text) (= (get n :kind) :comment)) (get n :text)
          (contains? (get n :props) "innerHTML") (get (get n :props) "innerHTML")
          :else (apply str (map text-content (get n :children))))))

(defn set-text-content! [h v]
  (let [id (nid h) n (node id)]
    (if (= (get n :kind) :text)
      (do (update-node! id (fn [x] (assoc x :text (j/to-str v)))) (op! ["pr" id "nodeValue" (j/to-str v)]))
      (do (clear-children! id)
          ;; textContent replaces EVERY child of the page's node, the ones the program never made too (the mount
          ;; element's own markup: "Loading…" — MEASURED 2026-10-27, vs/ex/reagami_counter's first render left it
          ;; above the counter, the shadow knowing no child to remove)
          (op! ["pr" id "textContent" ""])
          (update-node! id (fn [x] (assoc x :props (dissoc (get x :props) "innerHTML"))))
          (when (and (not (nil? v)) (not (= (j/to-str v) "")))
            (append-child! h (create-text! v)))))
    nil))

;; ── serializing (the shadow as HTML: what a test reads) ──────────────────────────────────────────────────────────
(def -void #{"AREA" "BASE" "BR" "COL" "EMBED" "HR" "IMG" "INPUT" "LINK" "META" "SOURCE" "TRACK" "WBR"})

(defn- esc-text [s] (clojure.string/escape (j/to-str s) {"&" "&amp;" "<" "&lt;" ">" "&gt;"}))
(defn- esc-attr [s] (clojure.string/escape (j/to-str s) {"&" "&amp;" "\"" "&quot;"}))

(defn outer-html [id]
  (let [n (node id) k (get n :kind)]
    (cond
      (= k :text) (esc-text (get n :text))
      (= k :comment) (str "<!--" (get n :text) "-->")
      (or (= k :document) (= k :fragment)) (apply str (map outer-html (get n :children)))
      :else (let [t (clojure.string/lower-case (get n :tag))
                  attrs (apply str (map (fn [a] (str " " (nth a 0) "=\"" (esc-attr (nth a 1)) "\"")) (get n :attrs)))]
              (if (contains? -void (get n :tag))
                (str "<" t attrs ">")
                (str "<" t attrs ">" (inner-html id) "</" t ">"))))))

(defn inner-html [id]
  (let [n (node id)]
    (if (contains? (get n :props) "innerHTML")
      (get (get n :props) "innerHTML")
      (apply str (map outer-html (get n :children))))))

;; ── finding nodes ────────────────────────────────────────────────────────────────────────────────────────────────
;; (not `descendants`: a vs. def's name is read by its tail at the link, and that one is a core name)
(defn- descendant-ids [id]
  (mapcat (fn [k] (cons k (descendant-ids k))) (get (node id) :children)))

(defn- matches-simple?
  "does element id match one simple selector: tag, #id, .class, tag.class, tag#id, [attr], [attr=v] (a compound of
   those, no combinators)"
  [id sel]
  (let [n (node id)]
    (and (= (get n :kind) :element)
         (let [parts (re-seq #"[#.]?[\w-]+|\[[^\]]+\]|\*" sel)]
           (every? (fn [p]
                     (cond (= p "*") true
                           (clojure.string/starts-with? p "#") (= (get-attr (handle id) "id") (subs p 1))
                           (clojure.string/starts-with? p ".") (>= (index-in (class-list (handle id)) (subs p 1)) 0)
                           (clojure.string/starts-with? p "[")
                             (let [body (subs p 1 (dec (count p))) i (clojure.string/index-of body "=")]
                               (if (nil? i)
                                 (not (nil? (get-attr (handle id) body)))
                                 (= (get-attr (handle id) (subs body 0 i))
                                    (clojure.string/replace (subs body (inc i)) #"^[\"']|[\"']$" ""))))
                           :else (= (clojure.string/upper-case p) (get n :tag))))
                   parts)))))

(defn- matches? [id sel]
  (let [sels (map trim-str (clojure.string/split sel #","))]
    (boolean (some (fn [s]
                     ;; descendant combinators: the last compound matches id, each earlier one an ancestor in order
                     (let [cs (vec (remove (fn [x] (= x "")) (clojure.string/split s #"\s+")))]
                       (and (> (count cs) 0)
                            (matches-simple? id (peek cs))
                            (loop [k (- (count cs) 2) a (get (node id) :parent)]
                              (cond (< k 0) true
                                    (nil? a) false
                                    (matches-simple? a (nth cs k)) (recur (dec k) (get (node a) :parent))
                                    :else (recur k (get (node a) :parent)))))))
                   sels))))

(defn query-selector-all [root sel] (vec (filter (fn [k] (matches? k sel)) (descendant-ids root))))
(defn query-selector [root sel] (first (query-selector-all root sel)))

(defn- connected? [id] (loop [k id] (cond (nil? k) false (= k 1) true :else (recur (get (node k) :parent)))))

;; ── listeners and events ─────────────────────────────────────────────────────────────────────────────────────────
(def -listeners (atom {}))     ; lid -> {:node id :type t :f f :capture bool}
(def -next-lid (atom 0))
(def -prevent (atom {}))       ; [node type] -> the prevent declaration the page applies synchronously

(defn- opt [opts k] (cond (map? opts) (j/get-prop opts k) (boolean? opts) (if (= k "capture") opts nil) :else nil))

(defn prevent-default!
  "declares, before a listener of `type` on node `h` is added, that the page prevents the default action of that event
   synchronously: true always, or a vector of key chords (\"Ctrl+s\", \"Tab\"). A worker cannot call preventDefault
   in time (design §4.3); a handler's (.preventDefault e) is recorded on the event, nothing more"
  [h type how]
  (swap! -prevent assoc [(nid h) type] how)
  nil)

(defn add-listener! [h type f opts]
  (let [id (nid h)
        cap (boolean (opt opts "capture"))
        ;; NOTE: the dup check compares :f by IDENTITY (identical?), never by deep equality. Function equality
        ;; here is deep (closures capture their environment) and scanning all listeners with it is O(n^2) in both
        ;; time and retained garbage — 200 minimap rows killed the worker this way (exit 134). Identity is a block
        ;; compare: re-adding the same fn value is the DOM no-op re-add; a different fn is a second listener of
        ;; the same type, as the DOM (and dom_test) has it. replicant :set-event-handler removes the old one
        ;; before adding, so its re-renders still hold one listener per (node, type, capture).
        dup (some (fn [e]
                    (let [l (val e)]
                      (and (= (get l :node) id) (= (get l :type) type)
                           (= (get l :capture) cap) (identical? (get l :f) f))))
                  (deref -listeners))]
    (when (not dup)
      (let [lid (swap! -next-lid inc)
            pv (get (deref -prevent) [id type])]
        (swap! -listeners assoc lid {:node id :type type :f f :capture cap})
        (op! ["on"
              id
              type
              lid
              (merge {"capture" cap "passive" (boolean (opt opts "passive"))}
                     (if (nil? pv) {} {"prevent" pv}))])))
    nil))

(defn remove-listener! [h type f opts]
  ;; NOTE: matches on (node, type, capture, f-by-identity) — see add-listener! for why deep function equality is
  ;; avoided and identity is not. The caller (replicant :set-event-handler) passes the previously registered fn,
  ;; the same value it added, so identity finds exactly its listener among any others of the same type.
  (let [id (nid h)
        cap (boolean (opt opts "capture"))
        hit (first (filter (fn [e]
                             (let [l (val e)]
                               (and (= (get l :node) id) (= (get l :type) type)
                                    (= (get l :capture) cap)
                                    (identical? (get l :f) f))))
                           (deref -listeners)))]
    (when hit
      (swap! -listeners dissoc (key hit))
      (op! ["off" id type (key hit)]))
    nil))

(defn- host-op!
  "an event the page delivered is still being dispatched when the program runs (the page's JSPI host resumes the program
   in the microtask checkpoint after its listener returns: vs/term/hosts/browser/jspi.js), so the program's
   preventDefault / stopPropagation is also an op the page applies to that live event at once — written now, not at the
   next flush. With no page, a worker host, or an event the program made itself, nothing is written (the page's
   current event is then gone, and its `pd` / `sp` ops do nothing)."
  [e op]
  (when (and (browser?) (j/get-prop e "vsHost"))
    (op! [op])
    (flush!))
  nil)

(def event-proto
  {"preventDefault" (fn [e] (j/set-prop! e "defaultPrevented" true) (host-op! e "pd") nil)
   "stopPropagation" (fn [e] (j/set-prop! e "vsStopped" true) (host-op! e "sp") nil)
   "stopImmediatePropagation" (fn [e] (j/set-prop! e "vsStopped" true) (j/set-prop! e "vsStoppedNow" true) (host-op! e "sp") nil)
   "composedPath" (fn [e] (j/array-of (j/get-prop e "vsPath")))})

(defn make-event
  "an event object: `type`, the target's handle, and the fields the page captured (key, clientX, data …)"
  [type target fields]
  (j/make-box "js.Event"
              (concat [["type" type] ["target" target] ["currentTarget" target] ["defaultPrevented" false]
                       ["bubbles" true] ["timeStamp" (j/now-ms)]]
                      (map (fn [e] [(nth e 0) (nth e 1)]) fields))))

(defn- call-listener [l e h]
  (j/set-prop! e "currentTarget" h)
  (try (j/call-flex (get l :f) [e])
       (catch :default x (j/report-error (str "listener " (get l :type)) x))))

(defn- listeners-on [id type cap]
  (map val (sort-by key (filter (fn [e] (let [l (val e)] (and (= (get l :node) id) (= (get l :type) type)
                                                             (= (get l :capture) cap))))
                                (deref -listeners)))))

(defn dispatch-event!
  "dispatches event `e` (a js.Event, or a type string and a field map) at node `target` through the shadow tree:
   capture listeners root first, the target's, then bubbling ones target first, stopPropagation honoured — what the
   page does for a real event, run by the program itself (a test, element.click(), a popstate with no page). Answers
   whether the default was not prevented, as dispatchEvent does"
  ([target type fields] (dispatch-event! target (make-event type target (seq fields))))
  ([target e]
   (let [tid (nid target)
         type (j/get-prop e "type")
         path (loop [k tid acc []] (if (nil? k) acc (recur (get (node k) :parent) (conj acc k))))
         path (if (= (get (node tid) :kind) :window) [2] (conj path 2))]
     (j/set-prop! e "target" target)
     (j/set-prop! e "vsPath" (map handle path))
     (loop [ks (reverse (rest path))]                       ; capture: root first, the target's ancestors
       (when (and (seq ks) (not (j/get-prop e "vsStopped")))
         (doseq [l (listeners-on (first ks) type true)] (call-listener l e (handle (first ks))))
         (recur (rest ks))))
     (when (not (j/get-prop e "vsStopped"))                 ; the target: both kinds, in order
       (doseq [l (concat (listeners-on tid type true) (listeners-on tid type false))]
         (when (not (j/get-prop e "vsStoppedNow")) (call-listener l e target))))
     (when (j/js-truthy? (j/get-prop e "bubbles"))          ; bubbling: target's ancestors, nearest first
       (loop [ks (rest path)]
         (when (and (seq ks) (not (j/get-prop e "vsStopped")))
           (doseq [l (listeners-on (first ks) type false)] (call-listener l e (handle (first ks))))
           (recur (rest ks)))))
     (not (j/get-prop e "defaultPrevented")))))

;; ── the page's messages (fd 0, one JSON object a line) ───────────────────────────────────────────────────────────
;; the program has ONE fd 0 reader, vs.host's (vs/src/vs/host.vs): this namespace's messages are its :dom family
;; (the "ev" "pop" "a" "fetch" "xhr" "es" "wk" "hello" types), filed there as they arrive beside vs.host's own answers
(def -inbox (atom []))           ; messages read while waiting for an answer, dispatched by the loop
(def -next-q (atom 0))
(def -requests (atom {}))        ; request id -> fn of the answer message
(def -hello (atom {}))

(defn- read-messages!
  "the complete messages of the :dom family: those vs.host has filed already, else what fd 0 brings within `ms` (nil:
   until something arrives). A message filed while the program waited on another family (a click read during a fetch's
   wait) is answered at once: pumping first blocked it behind the next timer (measured, a chat page: a click delivered 14,988
   ms late, at the page's 15 s refresh)"
  [ms]
  (let [filed (host/take-events! :dom)]
    (if (seq filed)
      filed
      (do (host/pump! ms)
          (host/take-events! :dom)))))

(defn- host-node [v]
  ;; a node id the page sent: a node the program knows, or one the page made (negative)
  (if (number? v) (handle v) nil))

(declare navigate-to!)

(defn- deliver! [m]
  (let [t (get m "t")]
    (cond
      (= t "ev") (let [l (get (deref -listeners) (get m "l"))]
                   (when l
                     (let [target (host-node (get m "target"))
                           fields (get m "f")
                           e (make-event (get m "type") target (if (map? fields) (seq fields) nil))
                           _ (j/set-prop! e "vsHost" true)]
                       ;; the page's values of the target arrive with the event: the shadow keeps them
                       (when (and target (map? fields))
                         (doseq [k ["value" "checked" "selectionStart" "selectionEnd" "scrollTop"]]
                           (when (contains? fields k)
                             (update-node! (nid target) (fn [n] (assoc n :props (assoc (get n :props) k (get fields k))))))))
                       (call-listener l e (handle (get l :node))))))
      (= t "pop") (navigate-to! (get m "href") (get m "state") true)
      (contains? (deref -requests) (get m "r"))
        (let [f (get (deref -requests) (get m "r"))]
          (when (not (get m "more")) (swap! -requests dissoc (get m "r")))
          (f m))
      (= t "hello") (reset! -hello m)
      :else nil)))

(defn query
  "asks the page `kind` with args and waits for its answer (nil without a page)"
  [kind args]
  (if (browser?)
    (let [qid (swap! -next-q inc)]
      (op! (vec (concat ["q" qid kind] args)))
      (flush!)
      (loop []
        (let [ms (read-messages! nil)
              hit (first (filter (fn [m] (and (= (get m "t") "a") (= (get m "q") qid))) ms))]
          (swap! -inbox into (remove (fn [m] (and (= (get m "t") "a") (= (get m "q") qid))) ms))
          (cond hit (get hit "v")
                (not (host/open?)) nil
                :else (recur)))))
    nil))

(defn request!
  "sends op `cmd` (its request id at index 1) and calls `f` with each answer message carrying that id"
  [cmd f]
  (swap! -requests assoc (nth cmd 1) f)
  (op! cmd)
  nil)

(defn- pending? [] (and (browser?) (host/open?)))

(defn- wait! [ms]
  (flush!)
  (let [inbox (deref -inbox)]
    (if (> (count inbox) 0)
      (do (reset! -inbox []) (doseq [m inbox] (deliver! m)))
      (doseq [m (read-messages! ms)] (deliver! m))))
  (flush!)
  nil)

(defn run!
  "the program's last form: the event loop — microtasks, timers, and (with a page) the page's events — until nothing
   is pending; with a page that is until the page closes"
  []
  (flush!)
  (when (browser?) (j/set-host! {:pending? pending? :wait wait!}))
  (j/run-loop!)
  (flush!)
  nil)

;; ── location and history ─────────────────────────────────────────────────────────────────────────────────────────
(def -location (atom {"href" "http://localhost/" "state" nil}))
(def -history (atom {:entries [["http://localhost/" nil]] :index 0}))

(defn- url-parts [href]
  (let [m (re-matches #"(?:([a-zA-Z][a-zA-Z0-9+.-]*):)?(?://([^/?#]*))?([^?#]*)(\?[^#]*)?(#.*)?" (j/to-str href))]
    {"protocol" (if (nth m 1) (str (nth m 1) ":") "") "host" (or (nth m 2) "")
     "hostname" (first (clojure.string/split (or (nth m 2) "") #":"))
     "pathname" (if (= "" (nth m 3)) "/" (nth m 3)) "search" (or (nth m 4) "") "hash" (or (nth m 5) "")}))

(defn resolve-url
  "url against the current location (absolute, /rooted, ?query, #hash or relative)"
  [url]
  (let [u (j/to-str url)
        here (get (deref -location) "href")
        p (url-parts here)
        origin (str (get p "protocol") "//" (get p "host"))]
    (cond (re-find #"^[a-zA-Z][a-zA-Z0-9+.-]*:" u) u
          (clojure.string/starts-with? u "//") (str (get p "protocol") u)
          (clojure.string/starts-with? u "/") (str origin u)
          (clojure.string/starts-with? u "?") (str origin (get p "pathname") u)
          (clojure.string/starts-with? u "#") (str origin (get p "pathname") (get p "search") u)
          :else (let [dir (let [pn (get p "pathname") i (clojure.string/last-index-of pn "/")] (subs pn 0 (inc i)))]
                  (str origin dir u)))))

(defn set-location-href! [href] (swap! -location assoc "href" href) nil)

(defn location-get [k]
  (let [href (get (deref -location) "href")]
    (if (= k "href") href
        (if (= k "origin") (let [p (url-parts href)] (str (get p "protocol") "//" (get p "host")))
            (get (url-parts href) k)))))

(defn history-push! [state url replace?]
  (let [href (if (nil? url) (get (deref -location) "href") (resolve-url url))]
    (swap! -history (fn [h] (if replace?
                              (assoc h :entries (assoc (get h :entries) (get h :index) [href state]))
                              (let [es (conj (subvec (get h :entries) 0 (inc (get h :index))) [href state])]
                                {:entries es :index (dec (count es))}))))
    (reset! -location {"href" href "state" state})
    (op! ["hist" (if replace? "replace" "push") state href])
    nil))

(defn navigate-to!
  "the location becomes href (a popstate from the page, or the program's own back/forward): popstate is dispatched at
   window when `pop?`"
  [href state pop?]
  (reset! -location {"href" href "state" state})
  (when pop? (dispatch-event! (handle 2) (make-event "popstate" (handle 2) [["state" state]])))
  nil)

(defn history-go! [n]
  (if (browser?)
    (op! ["hist" "go" n])
    (let [h (deref -history) i (+ (get h :index) n)]
      (when (and (>= i 0) (< i (count (get h :entries))) (not (= n 0)))
        (swap! -history assoc :index i)
        (let [entry (nth (get h :entries) i)]
          ;; popstate is a task: it runs after the code that called back() / go()
          (j/set-timer! (fn [] (navigate-to! (nth entry 0) (nth entry 1) true)) 0 false)))))
  nil)

;; ── fetch, XMLHttpRequest, EventSource, Worker ──────────────────────────────────────────────────────────────────
(def -next-req (atom 0))

(defn- headers-object [hs]
  (j/make-box "js.Headers" [["vsMap" (into {} (map (fn [e] [(clojure.string/lower-case (j/to-str (key e))) (val e)])
                                                     (if (map? hs) hs {})))]]))

(defn- response-object [m]
  (let [body (or (get m "body") "")]
    (j/make-box "js.Response"
                [["ok" (boolean (get m "ok"))] ["status" (get m "status")] ["statusText" (or (get m "statusText") "")]
                 ["url" (get m "url")] ["headers" (headers-object (get m "headers"))] ["vsBody" body]])))

(defn- init-map [init]
  (if (nil? init)
    {}
    (let [hs (j/get-prop init "headers")]
      {"method" (or (j/get-prop init "method") "GET")
       "headers" (cond (nil? hs) {} (j/box? hs) (into {} (map (fn [k] [k (j/get-prop hs k)]) (j/own-keys hs))) :else hs)
       "body" (j/get-prop init "body")})))

(defn fetch!
  "fetch(url, init): a promise of the Response the page's fetch answers (without a page: a TypeError, as a failed
   network request)"
  [url init]
  (let [p (promise/make-pending)]
    (if (browser?)
      (let [rid (swap! -next-req inc)]
        (request! ["fetch" rid (resolve-url url) (init-map init)]
                  (fn [m] (if (get m "error")
                            (promise/reject! p (j/js-error "js.TypeError" (str "Failed to fetch: " (get m "error"))))
                            (promise/resolve! p (response-object m))))))
      (promise/reject! p (j/js-error "js.TypeError" "Failed to fetch: no page (VS_DOM unset)")))
    p))

(defn- xhr-fire! [x type]
  (let [h (j/get-prop x (str "on" type))]
    (when (or (fn? h) (and (map? h) (fn? (get h :vs-call)))) (j/call-flex h [(make-event type x [])]))
    (doseq [f (get (j/get-prop x "vsListeners") type)] (j/call-flex f [(make-event type x [])]))))

(defn xhr-send! [x body]
  (if (browser?)
    (let [rid (swap! -next-req inc)]
      (request! ["xhr" rid (j/get-prop x "vsMethod") (resolve-url (j/get-prop x "vsUrl"))
                 (or (j/get-prop x "vsHeaders") {}) body]
                (fn [m]
                  (j/set-prop! x "status" (or (get m "status") 0))
                  (j/set-prop! x "statusText" (or (get m "statusText") ""))
                  (j/set-prop! x "responseText" (or (get m "body") ""))
                  (j/set-prop! x "response" (or (get m "body") ""))
                  (j/set-prop! x "vsResponseHeaders" (or (get m "headers") {}))
                  (j/set-prop! x "readyState" 4)
                  (xhr-fire! x "readystatechange")
                  (xhr-fire! x (if (get m "error") "error" "load"))
                  (xhr-fire! x "loadend"))))
    (j/set-timer! (fn [] (j/set-prop! x "readyState" 4) (j/set-prop! x "status" 0)
                    (xhr-fire! x "readystatechange") (xhr-fire! x "error") (xhr-fire! x "loadend"))
                  0 false))
  nil)

(defn px-handle
  "the handle of a page-side object: `oid` its id in the page's object registry, `type` the page's type hint
   (\"Function\", \"Map\", \"DOMRect\" …). A node handle carries :vs-node instead; the two handle kinds are
   distinct values, as the port's scope requires.

   The section this opens is the raw channel beside the shadow: the page runs a FIXED generic executor
   (vs/term/hosts/browser/dom.js) — get / set / call / construct over the page's own objects, addressed by
   wire values. A DOM node crosses as {\"$node\" id} (the registry above: 1 document … 6 #app, the program's
   from 17, the page's negative); any other page-side value crosses as {\"$obj\" oid}; plain data (strings,
   numbers, booleans, vectors, string- or keyword-keyed maps) crosses as itself, recursively; a page-side
   failure answers {\"$err\" msg} and px-decode throws it as a js.Error, so a blocking px call always
   completes. NO code crosses: the executor's op set is fixed (cljs-thread's proxy shipped `in` bodies to be
   evaluated on the screen; this bridge has no such op, deliberately), and a guest function cannot cross
   either — callbacks arrive through the event channel, px-raf! and px-observe! below. The shadow is
   untouched by this channel: a node the page makes through px-call is the page's, known to the program only
   by its handle. Guest-side proxy OBJECTS — property access on a handle reading through to the page, the
   batching and the shadow/selector caches — are a later packet's layer over these functions, not this one's."
  [oid type]
  {:vs-type "js.Object" :vs-obj oid :vs-proxy-type type})

(defn- px-target
  "a handle (a node handle or a page-side object handle) as its wire value"
  [h]
  (cond
    (and (map? h) (contains? h :vs-node)) {"$node" (get h :vs-node)}
    (and (map? h) (contains? h :vs-obj)) {"$obj" (get h :vs-obj)}
    :else (j/throw-type-error! (str "not a page handle: " (j/-describe h)))))

(def -px-max-depth
  8
  "how deep plain data may nest when it crosses to the page; the page's encoder falls back to an $obj handle
   past its own depth, and a guest value deeper than this is refused here rather than truncated")

(defn px-encode
  "a guest value as its wire value: a handle by reference, plain data recursively, anything else refused
   (a function never crosses — see the section note). Map keys cross as strings: a keyword by its name."
  ([v] (px-encode v 0))
  ([v depth]
    (cond
      (nil? v) nil
      (string? v) v
      (number? v) v
      (boolean? v) v
      (map? v)
      (if (or (contains? v :vs-node) (contains? v :vs-obj))
        (px-target v)
        (if (< depth -px-max-depth)
          (into {}
                (map (fn [e]
                       [(if (keyword? (key e))
                          (name (key e))
                          (j/to-str (key e)))
                        (px-encode (val e) (inc depth))]) v))
          (j/throw-type-error! "px: a value too deep to cross as data")))
      (vector? v)
      (if (< depth -px-max-depth)
        (mapv (fn [x] (px-encode x (inc depth))) v)
        (j/throw-type-error! "px: a value too deep to cross as data"))
      (sequential? v) (px-encode (vec v) depth)
      :else
      (j/throw-type-error! (str "px: a value that cannot cross as data: "
                                (j/-describe v))))))

(defn px-decode
  "a wire value as a guest value: $node a node handle, $obj a page-side handle, $err thrown as a js.Error,
   plain data recursively (its map keys stay the strings the page sent)"
  [w]
  (cond
    (map? w)
    (cond
      (contains? w "$node") (handle (get w "$node"))
      (contains? w "$obj") (px-handle (get w "$obj") (get w "t"))
      (contains? w "$err") (throw (j/js-error "js.Error" (get w "$err")))
      :else (into {} (map (fn [e] [(key e) (px-decode (val e))]) w)))
    (vector? w) (mapv px-decode w)
    :else w))

(defn- px-query
  "one blocking executor query (kind pxget | pxcall | pxnew | pxglobal): the answer decoded. Without a page
   there is nothing to execute on — an error, never a silent nil."
  [kind args]
  (if (browser?)
    (px-decode (query kind args))
    (throw (j/js-error "js.Error"
                       "px: no page (VS_DOM unset) — the proxy executor lives on the page"))))

(defn px-get
  "the page's value of property `nm` of `target` (a node handle or a page-side handle), read through a blocking
   query: a node answer comes back a handle, an object answer a page-side handle, plain data as itself"
  [target nm]
  (px-query "pxget" [(px-target target) (j/to-str nm)]))

(defn px-set!
  "sets property `nm` of `target` to `v` on the page: a queued op, applied in order with the program's other
   ops — a px-get after it reads the value it wrote (the query flushes first). Answers `v`."
  [target nm v]
  (op! ["pxs" (px-target target) (j/to-str nm) (px-encode v)])
  v)

(defn px-call
  "calls method `nm` of `target` on the page with `args`, through a blocking query; `nm` nil calls the target
   itself (a function handle). Arguments cross by px-encode: a node argument is a handle, as appendChild and
   d3's select take one"
  [target nm & args]
  (px-query "pxcall"
            (vec (concat [(px-target target) (if (nil? nm) nil (j/to-str nm))]
                   (map px-encode args)))))

(defn px-new
  "constructs on the page: (px-new ctor & args) is new ctor(...args) there — `ctor` a constructor handle,
   e.g. (px-global \"Map\") or a node's constructor read through px-get"
  [ctor & args]
  (px-query "pxnew" (vec (concat [(px-target ctor)] (map px-encode args)))))

(defn px-global
  "the page's global `nm` as a value: a node global (document) a node handle, a library or constructor global
   (d3, Map, canvas-confetti) a page-side handle — the explicit page-global handle source"
  [nm]
  (px-query "pxglobal" [(j/to-str nm)]))

(defn px-raf!
  "calls `f` with the timestamp of the page's next animation frame — the page's real requestAnimationFrame,
   not the 16 ms timer the window's requestAnimationFrame global is backed by here"
  [f]
  (let [rid (swap! -next-req inc)]
    (request! ["pxraf" rid] (fn [m] (j/call-flex f [(get m "v")])))
    nil))

(defn px-observe!
  "observes `target` with the page's observer of `kind` — \"mutation\", \"resize\" or \"intersection\" —
   calling `f` with each batch of entries (a vector of maps; an entry's \"target\" is decoded to its handle).
   `opts` crosses as plain data (for mutation the platform requires at least one of childList / attributes /
   characterData in it). Answers the observer's id, for px-unobserve!"
  [target kind f opts]
  (let [oid (swap! -next-req inc)]
    (request! ["pxobs" oid (j/to-str kind) (px-target target) (px-encode opts)]
      (fn [m] (j/call-flex f [(px-decode (get m "v"))])))
    oid))

(defn px-unobserve!
  "stops the observer `oid` (from px-observe!): the page disconnects it and this side forgets the callback"
  [oid]
  (swap! -requests dissoc oid)
  (op! ["pxunobs" oid])
  nil)

;; ── the classes ──────────────────────────────────────────────────────────────────────────────────────────────────
(defn- children-handles [h] (j/array-of (map handle (get (node (nid h)) :children))))
(defn- element-children [h] (j/array-of (map handle (filter (fn [k] (= (get (node k) :kind) :element))
                                                             (get (node (nid h)) :children)))))
(defn- sibling [h d]
  (let [id (nid h) p (get (node id) :parent)]
    (if (nil? p) nil
        (let [cs (get (node p) :children) i (+ (index-in cs id) d)]
          (if (and (>= i 0) (< i (count cs))) (handle (nth cs i)) nil)))))

(defn- rect-object [v]
  (let [v (if (map? v) v {})
        g (fn [k] (let [x (get v k)] (if (number? x) x 0)))]
    (j/make-object (mapv (fn [k] [k (g k)]) ["x" "y" "left" "top" "right" "bottom" "width" "height"]))))

(def node-methods
  {"appendChild" (fn [h c] (append-child! h c))
   "insertBefore" (fn [h c r] (insert-before! h c r))
   "removeChild" (fn [h c] (remove-child! h c))
   "replaceChild" (fn [h nw old] (replace-child! h nw old))
   "remove" (fn [h] (remove-node! h))
   "append" (fn [h & xs] (doseq [x xs] (append-child! h (if (string? x) (create-text! x) x))) nil)
   "prepend" (fn [h & xs] (let [f (first (get (node (nid h)) :children))]
                            (doseq [x xs] (insert-before! h (if (string? x) (create-text! x) x) (handle f))) nil))
   "replaceChildren" (fn [h & xs] (clear-children! (nid h))
                       (doseq [x xs] (append-child! h (if (string? x) (create-text! x) x))) nil)
   "contains" (fn [h o] (let [a (nid h)] (loop [k (id-of o)] (cond (nil? k) false (= k a) true
                                                                     :else (recur (get (node k) :parent))))))
   "hasChildNodes" (fn [h] (> (count (get (node (nid h)) :children)) 0))
   "addEventListener" (fn [h t f & r] (add-listener! h t f (first r)))
   "removeEventListener" (fn [h t f & r] (remove-listener! h t f (first r)))
   "dispatchEvent" (fn [h e] (dispatch-event! h e))
   "isSameNode" (fn [h o] (= (id-of h) (id-of o)))
   "cloneNode" (fn [h & r]
                 (let [deep (first r)
                       copy (fn copy [id]
                              (let [n (node id) nid2 (new-id!)]
                                (put-node! (assoc n :id nid2 :parent nil :children []))
                                (cond (= (get n :kind) :text) (op! ["tx" nid2 (get n :text)])
                                      (= (get n :kind) :comment) (op! ["cm" nid2 (get n :text)])
                                      :else (do (op! (if (nil? (get n :ns)) ["el" nid2 (clojure.string/lower-case (get n :tag))]
                                                         ["el" nid2 (get n :tag) (get n :ns)]))
                                                (doseq [a (get n :attrs)] (op! ["at" nid2 (nth a 0) (nth a 1)]))))
                                (when deep (doseq [k (get n :children)] (append-child! (handle nid2) (handle (copy k)))))
                                nid2))]
                   (handle (copy (nid h)))))})

(def element-methods
  (merge node-methods
         {"setAttribute" (fn [h n v] (set-attr! h n v))
          "setAttributeNS" (fn [h ns n v] (set-attr! h n v ns))
          "getAttribute" (fn [h n] (get-attr h n))
          "getAttributeNS" (fn [h ns n] (get-attr h n))
          "removeAttribute" (fn [h n] (remove-attr! h n))
          "removeAttributeNS" (fn [h ns n] (remove-attr! h n))
          "hasAttribute" (fn [h n] (not (nil? (get-attr h n))))
          "toggleAttribute" (fn [h n & r] (let [on (if (empty? r) (nil? (get-attr h n)) (first r))]
                                            (if on (set-attr! h n "") (remove-attr! h n)) on))
          "querySelector" (fn [h sel] (handle (query-selector (nid h) sel)))
          "querySelectorAll" (fn [h sel] (j/array-of (map handle (query-selector-all (nid h) sel))))
          "getElementsByTagName" (fn [h t] (j/array-of (map handle (query-selector-all (nid h) t))))
          "getElementsByClassName" (fn [h c] (j/array-of (map handle (query-selector-all (nid h) (str "." c)))))
          "matches" (fn [h sel] (matches? (nid h) sel))
          "closest" (fn [h sel] (loop [k (nid h)] (cond (nil? k) nil (matches? k sel) (handle k)
                                                        :else (recur (get (node k) :parent)))))
          "focus" (fn [h & _] (op! ["fo" (nid h)]) (swap! -hello assoc "active" (nid h)) nil)
          "blur" (fn [h] (op! ["bl" (nid h)]) nil)
          "click" (fn [h] (dispatch-event! h "click" {}) nil)
          "getBoundingClientRect" (fn [h] (rect-object (query "rect" [(nid h)])))
          "getClientRects" (fn [h] (j/array-of [(rect-object (query "rect" [(nid h)]))]))
          "scrollIntoView" (fn [h & r] (op! ["sv" (nid h)]) nil)
          "setSelectionRange" (fn [h a b & r] (op! ["pr" (nid h) "selectionStart" a])
                                (op! ["pr" (nid h) "selectionEnd" b]) nil)
          "select" (fn [h] (op! ["pr" (nid h) "vsSelect" true]) nil)}))

(def node-getters
  {"nodeType" (fn [h] (let [k (get (node (nid h)) :kind)]
                        (cond (= k :element) 1 (= k :text) 3 (= k :comment) 8 (= k :document) 9 (= k :fragment) 11 :else 1)))
   "nodeName" (fn [h] (get (node (nid h)) :tag))
   "childNodes" children-handles
   "firstChild" (fn [h] (handle (first (get (node (nid h)) :children))))
   "lastChild" (fn [h] (handle (last (get (node (nid h)) :children))))
   "parentNode" (fn [h] (handle (get (node (nid h)) :parent)))
   "parentElement" (fn [h] (let [p (get (node (nid h)) :parent)] (if (= (get (node p) :kind) :element) (handle p) nil)))
   "nextSibling" (fn [h] (sibling h 1))
   "previousSibling" (fn [h] (sibling h -1))
   "isConnected" (fn [h] (connected? (nid h)))
   "ownerDocument" (fn [h] (handle 1))
   "textContent" (fn [h] (text-content (nid h)))})

(def element-getters
  (merge node-getters
         {"tagName" (fn [h] (get (node (nid h)) :tag))
          "localName" (fn [h] (clojure.string/lower-case (get (node (nid h)) :tag)))
          "namespaceURI" (fn [h] (or (get (node (nid h)) :ns) "http://www.w3.org/1999/xhtml"))
          "children" element-children
          "childElementCount" (fn [h] (count (element-children h)))
          "firstElementChild" (fn [h] (first (element-children h)))
          "lastElementChild" (fn [h] (last (element-children h)))
          "nextElementSibling" (fn [h] (loop [s (sibling h 1)] (cond (nil? s) nil (= (get (node (nid s)) :kind) :element) s
                                                                     :else (recur (sibling s 1)))))
          "previousElementSibling" (fn [h] (loop [s (sibling h -1)] (cond (nil? s) nil (= (get (node (nid s)) :kind) :element) s
                                                                          :else (recur (sibling s -1)))))
          "classList" (fn [h] {:vs-type "js.DOMTokenList" :vs-node (nid h)})
          "style" (fn [h] {:vs-type "js.CSSStyleDeclaration" :vs-node (nid h)})
          "dataset" (fn [h] {:vs-type "js.DOMStringMap" :vs-node (nid h)})
          "innerHTML" (fn [h] (inner-html (nid h)))
          "outerHTML" (fn [h] (outer-html (nid h)))
          "attributes" (fn [h] (j/array-of (map (fn [a] (j/js-object "name" (nth a 0) "value" (nth a 1)))
                                                (get (node (nid h)) :attrs))))
          "*" (fn [h p] (prop-get h p))}))

(def element-setters
  {"textContent" (fn [h v] (set-text-content! h v))
   "*" (fn [h p v] (prop-set! h p v))})

(defn- data-key->attr [k] (str "data-" (camel->kebab k)))

(defn register-classes! []
  (j/register-class! "js.Node" {:super "js.Object" :methods node-methods :getters node-getters})
  (j/register-class! "js.HTMLElement" {:super "js.Node" :methods element-methods :getters element-getters
                                       :setters element-setters})
  (j/register-class! "js.DocumentFragment" {:super "js.Node" :methods node-methods
                                            :getters (merge node-getters {"children" element-children})})
  (j/register-class! "js.Text" {:super "js.Node" :methods node-methods
                                :getters (merge node-getters {"data" (fn [h] (get (node (nid h)) :text))
                                                              "nodeValue" (fn [h] (get (node (nid h)) :text))
                                                              "wholeText" (fn [h] (get (node (nid h)) :text))
                                                              "length" (fn [h] (count (get (node (nid h)) :text)))})
                                :setters {"data" (fn [h v] (set-text-content! h v))
                                          "nodeValue" (fn [h v] (set-text-content! h v))
                                          "textContent" (fn [h v] (set-text-content! h v))}})
  (j/register-class! "js.Comment" {:super "js.Text"})
  (j/register-class! "js.DOMTokenList"
    {:super "js.Object"
     :methods {"add" (fn [t & cs] (doseq [c cs] (class-add! (handle (get t :vs-node)) c)) nil)
               "remove" (fn [t & cs] (doseq [c cs] (class-remove! (handle (get t :vs-node)) c)) nil)
               "contains" (fn [t c] (>= (index-in (class-list (handle (get t :vs-node))) c) 0))
               "toggle" (fn [t c & r] (let [h (handle (get t :vs-node))
                                            on (if (empty? r) (< (index-in (class-list h) c) 0) (j/js-truthy? (first r)))]
                                        (if on (class-add! h c) (class-remove! h c)) on))
               "item" (fn [t i] (nth (class-list (handle (get t :vs-node))) i nil))
               "toString" (fn [t] (clojure.string/join " " (class-list (handle (get t :vs-node)))))}
     :getters {"length" (fn [t] (count (class-list (handle (get t :vs-node)))))
               "value" (fn [t] (clojure.string/join " " (class-list (handle (get t :vs-node)))))}})
  (j/register-class! "js.CSSStyleDeclaration"
    {:super "js.Object"
     :methods {"setProperty" (fn [s p v & _] (set-style! (handle (get s :vs-node)) p v))
               "removeProperty" (fn [s p] (let [old (get-style (handle (get s :vs-node)) p)]
                                            (set-style! (handle (get s :vs-node)) p nil) old))
               "getPropertyValue" (fn [s p] (get-style (handle (get s :vs-node)) p))}
     :getters {"cssText" (fn [s] (style-text (get (node (get s :vs-node)) :style)))
               "*" (fn [s p] (get-style (handle (get s :vs-node)) (camel->kebab p)))}
     :setters {"cssText" (fn [s v] (set-attr! (handle (get s :vs-node)) "style" v))
               "*" (fn [s p v] (set-style! (handle (get s :vs-node)) (camel->kebab p) v))}})
  (j/register-class! "js.DOMStringMap"
    {:super "js.Object"
     :getters {"*" (fn [d p] (get-attr (handle (get d :vs-node)) (data-key->attr p)))}
     :setters {"*" (fn [d p v] (set-attr! (handle (get d :vs-node)) (data-key->attr p) v))}})
  (j/register-class! "js.Document"
    {:super "js.Node"
     :methods (merge node-methods
                     {"createElement" (fn [d t & _] (create-element! t nil))
                      "createElementNS" (fn [d ns t & _] (create-element! t ns))
                      "createTextNode" (fn [d t] (create-text! t))
                      "createComment" (fn [d t] (create-comment! t))
                      "createDocumentFragment" (fn [d] (create-fragment!))
                      "getElementById" (fn [d i] (handle (first (filter (fn [k] (= (get-attr (handle k) "id") i))
                                                                        (descendant-ids 1)))))
                      "querySelector" (fn [d sel] (handle (query-selector 1 sel)))
                      "querySelectorAll" (fn [d sel] (j/array-of (map handle (query-selector-all 1 sel))))
                      "getElementsByTagName" (fn [d t] (j/array-of (map handle (query-selector-all 1 t))))
                      "getSelection" (fn [d] (selection-object))
                      "hasFocus" (fn [d] true)})
     :getters (merge node-getters
                     {"body" (fn [d] (handle 3)) "head" (fn [d] (handle 4)) "documentElement" (fn [d] (handle 5))
                      "activeElement" (fn [d] (let [a (if (browser?) (query "active" []) (get (deref -hello) "active"))]
                                                (if (number? a) (handle a) (handle 3))))
                      "location" (fn [d] {:vs-type "js.Location"}) "defaultView" (fn [d] (handle 2))
                      "readyState" (fn [d] "complete")
                      "title" (fn [d] (or (get (get (node 1) :props) "title") ""))})
     :setters {"title" (fn [d v] (update-node! 1 (fn [n] (assoc n :props (assoc (get n :props) "title" v))))
                         (op! ["pr" 1 "title" v]))}})
  (j/register-class! "js.Window"
    {:super "js.Node"
     :methods {"addEventListener" (fn [h t f & r] (add-listener! h t f (first r)))
               "removeEventListener" (fn [h t f & r] (remove-listener! h t f (first r)))
               "dispatchEvent" (fn [h e] (dispatch-event! h e))
               "requestAnimationFrame" (fn [w f] (request-animation-frame! f))
               "cancelAnimationFrame" (fn [w id] (j/clear-timer! id))
               "getComputedStyle" (fn [w el & _] (computed-style el))
               "getSelection" (fn [w] (selection-object))
               "scrollTo" (fn [w & a] (op! (vec (concat ["scroll"] a))) nil)
               "alert" (fn [w & a] (op! ["log" "warn" (j/to-str (first a))]) nil)
               "fetch" (fn [w url & r] (fetch! url (first r)))
               "setTimeout" (fn [w f & r] (j/set-timer! (fn [] (j/call-flex f (vec (rest r)))) (first r) false))
               "clearTimeout" (fn [w id] (j/clear-timer! id))}
     :getters {"document" (fn [w] (handle 1)) "location" (fn [w] {:vs-type "js.Location"})
               "history" (fn [w] {:vs-type "js.History"}) "window" (fn [w] (handle 2)) "self" (fn [w] (handle 2))
               "innerWidth" (fn [w] (or (get (deref -hello) "w") 1024))
               "innerHeight" (fn [w] (or (get (deref -hello) "h") 768))
               "devicePixelRatio" (fn [w] (or (get (deref -hello) "dpr") 1))
               "localStorage" (fn [w] (j/global "localStorage"))
               "navigator" (fn [w] (j/global "navigator"))
               "*" (fn [w p] (if (j/global? p) (j/global p) nil))}
     :setters {"*" (fn [w p v] (j/set-global! p v))}})
  (j/register-class! "js.Location"
    {:super "js.Object"
     :methods {"assign" (fn [l u] (history-push! nil u false) (op! ["nav" (resolve-url u)]) nil)
               "replace" (fn [l u] (history-push! nil u true) (op! ["nav" (resolve-url u)]) nil)
               "reload" (fn [l] (op! ["reload"]) nil)
               "toString" (fn [l] (location-get "href"))}
     :getters {"*" (fn [l p] (location-get p))}
     :setters {"href" (fn [l v] (history-push! nil v false) (op! ["nav" (resolve-url v)]))
               "hash" (fn [l v] (let [h (if (clojure.string/starts-with? (j/to-str v) "#") (j/to-str v) (str "#" v))]
                                  (history-push! nil h false)
                                  (dispatch-event! (handle 2) (make-event "hashchange" (handle 2) []))))}})
  (j/register-class! "js.History"
    {:super "js.Object"
     :methods {"pushState" (fn [h st t & r] (history-push! st (first r) false))
               "replaceState" (fn [h st t & r] (history-push! st (first r) true))
               "back" (fn [h] (history-go! -1)) "forward" (fn [h] (history-go! 1))
               "go" (fn [h & r] (history-go! (or (first r) 0)))}
     :getters {"state" (fn [h] (get (deref -location) "state"))
               "length" (fn [h] (count (get (deref -history) :entries)))}})
  (j/register-class! "js.Event" {:super "js.Object" :methods event-proto})
  (j/register-class! "js.Response"
    {:super "js.Object"
     :methods {"text" (fn [r] (promise/resolved (j/get-prop r "vsBody")))
               "json" (fn [r] (let [p (promise/make-pending)]
                                (try (promise/resolve! p (j/call-global "JSON.parse" (j/get-prop r "vsBody")))
                                     (catch :default e (promise/reject! p e)))
                                p))
               "clone" (fn [r] r)}})
  (j/register-class! "js.Headers"
    {:super "js.Object"
     :methods {"get" (fn [hs k] (get (j/get-prop hs "vsMap") (clojure.string/lower-case (j/to-str k))))
               "has" (fn [hs k] (contains? (j/get-prop hs "vsMap") (clojure.string/lower-case (j/to-str k))))}})
  (j/register-class! "js.XMLHttpRequest"
    {:super "js.Object"
     :methods {"open" (fn [x m u & _] (j/set-prop! x "vsMethod" (clojure.string/upper-case (j/to-str m)))
                        (j/set-prop! x "vsUrl" u) (j/set-prop! x "readyState" 1) nil)
               "setRequestHeader" (fn [x k v] (j/set-prop! x "vsHeaders" (assoc (or (j/get-prop x "vsHeaders") {}) k v)) nil)
               "send" (fn [x & r] (xhr-send! x (first r)))
               "abort" (fn [x] nil)
               "getResponseHeader" (fn [x k] (let [hs (or (j/get-prop x "vsResponseHeaders") {})]
                                               (get hs (clojure.string/lower-case (j/to-str k)))))
               "getAllResponseHeaders" (fn [x] (apply str (map (fn [e] (str (key e) ": " (val e) "\r\n"))
                                                               (or (j/get-prop x "vsResponseHeaders") {}))))
               "addEventListener" (fn [x t f & _] (j/set-prop! x "vsListeners"
                                                               (update (or (j/get-prop x "vsListeners") {}) t
                                                                       (fn [fs] (conj (or fs []) f)))) nil)}})
  (j/register-class! "js.Selection"
    {:super "js.Object"
     :methods {"setBaseAndExtent" (fn [s an ao fn* fo]
                                    (op! ["sel" (id-of an) ao (id-of fn*) fo]) nil)
               "collapse" (fn [s n o] (op! ["sel" (id-of n) o (id-of n) o]) nil)
               "removeAllRanges" (fn [s] (op! ["sel" nil 0 nil 0]) nil)
               "toString" (fn [s] (or (j/get-prop s "vsText") ""))}})
  nil)

(defn selection-object []
  (let [v (query "sel" [])]
    (j/make-box "js.Selection"
                (if (map? v)
                  [["anchorNode" (host-node (get v "an"))] ["anchorOffset" (get v "ao")]
                   ["focusNode" (host-node (get v "fn"))] ["focusOffset" (get v "fo")]
                   ["isCollapsed" (and (= (get v "an") (get v "fn")) (= (get v "ao") (get v "fo")))]
                   ["rangeCount" (if (nil? (get v "an")) 0 1)] ["vsText" (get v "text")]]
                  [["anchorNode" nil] ["anchorOffset" 0] ["focusNode" nil] ["focusOffset" 0] ["isCollapsed" true]
                   ["rangeCount" 0]]))))

(defn computed-style [el]
  (let [v (query "computed" [(nid el)])
        st (if (map? v) v {})]
    (j/make-box "js.CSSStyleDeclaration2"
                [["vsMap" st]])))

(def -raf-seq (atom 0))
(defn request-animation-frame! [f]
  ;; the page paints about every 16 ms: the callback runs as a timer then, given the time
  (j/set-timer! (fn [] (j/call-flex f [(j/now-ms)])) 16 false))

(defn- storage-object []
  (let [m (atom {})]
    (j/make-box "js.Storage"
                [["getItem" (fn [k] (get (deref m) (j/to-str k)))]
                 ["setItem" (fn [k v] (swap! m assoc (j/to-str k) (j/to-str v)) nil)]
                 ["removeItem" (fn [k] (swap! m dissoc (j/to-str k)) nil)]
                 ["clear" (fn [] (reset! m {}) nil)]])))

(defn install!
  "registers the DOM classes and globals (document, window, location, history, fetch, XMLHttpRequest …); called by
   this namespace's load. With a page, the page's address and size come in the environment (VS_DOM_HREF, VS_DOM_W,
   VS_DOM_H — dom.js sets them), so a program reads them before its loop starts"
  []
  (init-document!)
  (let [href (System/getenv "VS_DOM_HREF")
        w (System/getenv "VS_DOM_W")
        h (System/getenv "VS_DOM_H")]
    (when (not (nil? href))
      (reset! -location {"href" href "state" nil})
      (reset! -history {:entries [[href nil]] :index 0}))
    (when (not (nil? w)) (swap! -hello assoc "w" (j/parse-int w 10)))
    (when (not (nil? h)) (swap! -hello assoc "h" (j/parse-int h 10))))
  (register-classes!)
  (j/register-class! "js.CSSStyleDeclaration2"
    {:super "js.Object"
     :methods {"getPropertyValue" (fn [s p] (or (get (j/get-prop s "vsMap") p) ""))}
     :getters {"*" (fn [s p] (or (get (j/get-prop s "vsMap") (camel->kebab p)) ""))}})
  (j/register-global! "document" (handle 1))
  (j/register-global! "window" (handle 2))
  (j/register-global! "location" {:vs-type "js.Location"})
  (j/register-global! "history" {:vs-type "js.History"})
  (j/register-global! "requestAnimationFrame" (fn [f] (request-animation-frame! f)))
  (j/register-global! "cancelAnimationFrame" (fn [id] (j/clear-timer! id)))
  (j/register-global! "getComputedStyle" (fn [el & _] (computed-style el)))
  (j/register-global! "fetch" (fn [url & r] (fetch! url (first r))))
  (j/register-global! "localStorage" (storage-object))
  (j/register-global! "sessionStorage" (storage-object))
  ;; make-object, not an 8-argument js-object: a call to a variadic arity from another compile window throws "Wrong
  ;; number of args" (MEASURED: a windowed compile of a vs.dom program, RUN-TRIP … (8); the same program in one
  ;; window runs) — the link's defect, named in docs/cljs-compat/design.md
  (j/register-global! "navigator" (j/make-object [["userAgent" "ValueScript vs.dom"] ["language" "en-US"]
                                                  ["platform" "wasm32"] ["onLine" true]]))
  (j/register-global! "XMLHttpRequest"
    (j/make-ctor "js.XMLHttpRequest" (fn [& _] (j/make-box "js.XMLHttpRequest" [["readyState" 0] ["status" 0]
                                                                                 ["responseText" ""]]))
                 nil [["DONE" 4] ["OPENED" 1] ["UNSENT" 0]]))
  (j/register-global! "Event"
    (j/make-ctor "js.Event" (fn [t & r] (let [o (first r)]
                                          (j/make-box "js.Event" [["type" t] ["bubbles" (boolean (and o (j/get-prop o "bubbles")))]
                                                                  ["defaultPrevented" false] ["detail" (if o (j/get-prop o "detail") nil)]])))
                 nil []))
  (j/register-global! "CustomEvent" (j/global "Event"))
  (j/register-global! "Node" (j/make-ctor "js.Node" nil nil [["ELEMENT_NODE" 1] ["TEXT_NODE" 3] ["COMMENT_NODE" 8]
                                                             ["DOCUMENT_NODE" 9]]))
  (j/register-global! "HTMLElement" (j/make-ctor "js.HTMLElement" nil nil []))
  (j/register-global! "Element" (j/make-ctor "js.HTMLElement" nil nil []))
  (j/register-global! "Text" (j/make-ctor "js.Text" nil nil []))
  nil)

(install!)
