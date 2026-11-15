(ns reagami.core
  "reagami on VS: borkdude/reagami v0.0.36 (562cf3d, src/reagami/core.cljc) ported to vs.dom. Hiccup in, the page's
   DOM patched: `(render root hiccup)` builds the vnode tree of `hiccup` and patches `root`'s children to it, as reagami
   does — a node of the same tag is kept and only the attributes, properties and listeners that changed are written
   (an attribute another library wrote, d3's transition of a width the hiccup never changes, is left alone); a child
   list whose length changed is rebuilt; a text node's text is set in place.

   The one difference is where a vnode lives. reagami keeps each vnode on its DOM node (an expando property); here the
   program holds the tree it rendered last, per root, each vnode carrying its node's vs.dom handle, so a patch reads
   the old tree from the program and writes only ops. Listeners: reagami assigns `on…` properties afresh every render;
   vs.dom carries no function to the page, so each node gets one listener per event type, which calls the handler the
   last render gave it. `:on-render` refs are called as reagami calls them — (ref node :mount nil) once a node is in
   the tree, (ref node :update data) on each render after, (ref node :unmount data) once it left — with the value the
   previous call returned as `data`.

   Hiccup: [:tag#id.class {attrs} children…]; a fn as the tag is a component, called with the rest; a seq child is
   spliced; nil, a string, a number or a boolean is text. Attributes: `:on-<event>` a listener, `:on-render` a ref,
   `:default-<attr>` the attribute, `:style` a map or a string, `:class` a string or a collection; checked, disabled,
   selected, value and innerHTML are properties; a false or nil attribute is absent."
  (:require [clojure.string :as str]
            [vs.cljs :as j]
            [vs.dom :as dom]))

(def svg-ns "http://www.w3.org/2000/svg")

(def ^:private properties #{"checked" "disabled" "selected" "value" "innerHTML"})

(defn property? [x] (contains? properties x))

(defn- parse-tag
  "[tag id class] of a hiccup tag string (\"div#id.a.b\" -> [\"div\" \"id\" \"a.b\"]), from hiccup, thanks @weavejester"
  [tag]
  (let [id-index (let [i (str/index-of tag "#")] (when (and i (pos? i)) i))
        class-index (let [i (str/index-of tag ".")] (when (and i (pos? i)) i))]
    [(cond id-index (subs tag 0 id-index)
           class-index (subs tag 0 class-index)
           :else tag)
     (when id-index
       (if class-index (subs tag (inc id-index) class-index) (subs tag (inc id-index))))
     (when class-index (subs tag (inc class-index)))]))

(defn hiccup-seq? [x] (and (not (string? x)) (seq? x) (not (vector? x))))

(defn- attr-name [k] (if (keyword? k) (name k) (str k)))

(defn- attr-value [v] (if (keyword? v) (name v) (str v)))

(defn- style-text [v]
  (if (map? v)
    (apply str (map (fn [[k x]] (str (attr-name k) ": " (attr-value x) ";")) v))
    (str v)))

(defn- class-text [v]
  (if (and (coll? v) (not (string? v))) (str/join " " (map attr-name (remove nil? v))) (attr-value v)))

(defn- event-type
  "the DOM event of an `on-…` attribute: on-click -> click, on-mouse-down -> mousedown"
  [k]
  (subs (str/replace k "-" "") 2))

(declare create-vnode*)

(defn- element-vnode [hiccup in-svg?]
  (let [tag0 (first hiccup)
        tag0 (if (keyword? tag0) (subs (str tag0) 1) tag0)
        [tag id class] (if (string? tag0) (parse-tag tag0) [tag0])
        first-child (when (> (count hiccup) 1) (nth hiccup 1))
        attrs (when (map? first-child) first-child)
        kids (if attrs (drop 2 hiccup) (rest hiccup))]
    (if (fn? tag)
      (create-vnode* (apply tag (rest hiccup)) in-svg?)
      (let [in-svg? (or in-svg? (= "svg" tag))
            children (vec (mapcat (fn [c] (if (hiccup-seq? c)
                                            (map (fn [x] (create-vnode* x in-svg?)) c)
                                            [(create-vnode* c in-svg?)]))
                                  kids))
            parsed (reduce
                     (fn [acc [k0 v]]
                       (let [k (attr-name k0)]
                         (cond
                           (= "on-render" k) (assoc acc :on-render v)
                           (str/starts-with? k "on") (assoc-in acc [:events (event-type k)] v)
                           (str/starts-with? k "default") (if (some? v)
                                                            (assoc-in acc [:attrs (str/replace (subs k 7) "-" "")]
                                                                      (attr-value v))
                                                            acc)
                           (= "style" k) (if (some? v) (assoc-in acc [:attrs "style"] (style-text v)) acc)
                           (= "class" k) (if v (assoc-in acc [:attrs "class"] (class-text v)) acc)
                           (property? k) (assoc-in acc [:props k] v)
                           ;; a false or nil attribute is absent: a later render without it removes it
                           v (assoc-in acc [:attrs k] (attr-value v))
                           :else acc)))
                     {:attrs {} :props {} :events {}}
                     attrs)
            from-tag (when class (str/replace class "." " "))
            parsed (if from-tag
                     (assoc-in parsed [:attrs "class"]
                               (if-let [c (get-in parsed [:attrs "class"])] (str c " " from-tag) from-tag))
                     parsed)
            parsed (if id (assoc-in parsed [:attrs "id"] id) parsed)]
        (merge parsed {:tag (if in-svg? tag (str/upper-case tag)) :svg? in-svg? :children children})))))

(defn- create-vnode* [hiccup in-svg?]
  (cond
    (or (nil? hiccup) (string? hiccup) (number? hiccup) (boolean? hiccup)) {:text (str hiccup)}
    (vector? hiccup) (element-vnode hiccup in-svg?)
    :else (throw (ex-info (str "Invalid hiccup: " (pr-str hiccup)) {:hiccup hiccup}))))

(defn- create-vnode [hiccup] (create-vnode* hiccup false))

;; ── listeners: one per (node, event type), calling the handler the last render gave it ────────────────────────────
(def ^:private -handlers (atom {}))   ;; [node-id type] -> fn

(defn- set-events! [h old new]
  (let [id (dom/id-of h)]
    (doseq [t (keys old)] (when-not (contains? new t) (swap! -handlers dissoc [id t])))
    (doseq [[t f] new]
      (when-not (contains? old t)
        ;; called as the page calls a handler: one that takes no argument (#(…)) ignores the event
        (dom/add-listener! h t (fn [e] (when-let [g (get (deref -handlers) [id t])] (j/call-flex g [e]))) nil))
      (swap! -handlers assoc [id t] f))))

(defn- attr-order
  "the attributes in the order they are written: as given, except that with a min or a max present value goes last
   (a range input clamps a value written before its bounds), as reagami's move-to-back does"
  [attrs]
  (if (or (contains? attrs "min") (contains? attrs "max"))
    (sort-by (fn [[k _]] (if (= k "value") 1 0)) attrs)
    (seq attrs)))

(defn- create-node
  "the vnode `v` made into a node (and its children, appended): `v` with :node, each child mounted"
  [v]
  (if (contains? v :text)
    (assoc v :node (dom/create-text! (:text v)))
    (let [h (dom/create-element! (:tag v) (when (:svg? v) svg-ns))]
      ;; attributes first, then properties: value goes last
      (doseq [[k x] (attr-order (:attrs v))] (dom/set-attr! h k x))
      (doseq [[k x] (:props v)] (dom/prop-set! h k x))
      (set-events! h {} (:events v))
      (let [kids (mapv create-node (:children v))]
        (doseq [k kids] (dom/append-child! h (:node k)))
        (assoc v :node h :children kids)))))

(defn- forget!
  "drops the handlers of a mounted tree that left the page"
  [m]
  (when-not (contains? m :text)
    (let [id (dom/id-of (:node m))]
      (swap! -handlers (fn [hs] (into {} (remove (fn [[[i _] _]] (= i id)) hs)))))
    (doseq [c (:children m)] (forget! c))))

(declare patch)

(defn- patch-one
  "the old mounted vnode `o` patched to `v` under `parent`: the new mounted vnode"
  [parent o v]
  (cond
    (and (contains? o :text) (contains? v :text))
    (do (when-not (= (:text o) (:text v)) (dom/set-text-content! (:node o) (:text v)))
        (assoc v :node (:node o)))

    (and (contains? o :tag) (contains? v :tag) (= (:tag o) (:tag v)))
    (let [h (:node o)
          oa (:attrs o) na (:attrs v)
          op (:props o) np (:props v)]
      (doseq [k (keys op)] (when-not (contains? np k) (dom/prop-set! h k nil)))
      (doseq [k (keys oa)] (when-not (contains? na k) (dom/remove-attr! h k)))
      ;; attributes first, then properties
      (doseq [[k x] (attr-order na)] (when-not (= x (get oa k)) (dom/set-attr! h k x)))
      (doseq [[k x] np] (when-not (= x (get op k)) (dom/prop-set! h k x)))
      (set-events! h (:events o) (:events v))
      (assoc v :node h :children (patch h (:children o) (:children v))))

    :else
    (let [m (create-node v)]
      (dom/replace-child! parent (:node m) (:node o))
      (forget! o)
      m)))

(defn- patch
  "`parent`'s mounted children `old` patched to the vnodes `new`: the new mounted children. A changed length rebuilds
   them, as reagami's replaceChildren does"
  [parent old new]
  (if (not= (count old) (count new))
    (do (doseq [o old] (dom/remove-child! parent (:node o)) (forget! o))
        (let [ms (mapv create-node new)]
          (doseq [m ms] (dom/append-child! parent (:node m)))
          ms))
    (mapv (fn [o v] (patch-one parent o v)) old new)))

;; ── refs (:on-render) ─────────────────────────────────────────────────────────────────────────────────────────────
(def ^:private -roots (atom {}))   ;; root node id -> {:children [mounted…] :refs {node-id {:ref f :node h :data d}}}

(defn- refs-of [ms]
  (reduce (fn [acc m]
            (if (contains? m :text)
              acc
              (merge (if-let [f (:on-render m)] (assoc acc (dom/id-of (:node m)) {:ref f :node (:node m)}) acc)
                     (refs-of (:children m)))))
          {} ms))

(defn- run-refs!
  "calls each ref: :mount for a node new to the tree, :update for one still in it, :unmount for one that left — the
   refs and their data after"
  [prev now]
  (doseq [[id r] prev]
    (when-not (contains? now id) ((:ref r) (:node r) :unmount (:data r))))
  (into {} (map (fn [[id r]]
                  (let [p (get prev id)
                        d (if p ((:ref r) (:node r) :update (:data p)) ((:ref r) (:node r) :mount nil))]
                    [id (assoc r :data d)]))
                now)))

(defn render
  "renders `hiccup` into `root` (a node handle): its children patched to the tree, the ops flushed to the page"
  [root hiccup]
  (let [rid (dom/id-of root)
        st (get (deref -roots) rid)
        ;; first render into this root: its children cleared, so every child is one this tree made
        old (if (nil? st) (do (dom/set-text-content! root "") []) (:children st))
        ms (patch root old [(create-vnode hiccup)])
        refs (run-refs! (:refs st {}) (refs-of ms))]
    (swap! -roots assoc rid {:children ms :refs refs})
    (dom/flush!)
    nil))
