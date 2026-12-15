(ns vs.replicant
  "vs.replicant — Christian Johansen's Replicant (no.cjohansen/replicant 2026.07.1, replicant.core + .dom + .alias +
   .string) in .vs (CLJSJ Phase 4; docs/webview-rewrite/phase-1-replicant.md, docs/cljs-compat/design.md §2.2): render
   hiccup into a DOM element and, on every later render into it, diff the new hiccup against the previous render's
   vdom and change only what differs. Events and life-cycle hooks are data dispatched through one function
   (set-dispatch!) or plain functions; aliases are namespaced keywords expanded by registered functions; nodes can
   mount and unmount through transition attributes.

   The port keeps replicant.core's algorithm on its :clj path (headers and vdom are positional vectors; the reader
   macros of replicant.hiccup-headers and replicant.vdom are the accessor fns below) and its answers. Its IRender
   protocol is a map of functions (the same operations, by the same names): `dom-renderer` drives vs.dom — the guest's
   document, the page's own through the bridge — and `logging-renderer` wraps one, recording each mutation (the tests'
   mutation log). Development asserts and the dev-key machinery are not ported.

   API: render · unmount · set-dispatch! · register-alias! · get-aliases · render-to-string · reconcile (the
   renderer-level entry, any renderer)." {:vs/lang true}
  (:require [vs.cljs :as j]
            [vs.dom :as dom]
            [eve.dom.core :as core]))

(defn- node-key
  "a page node's identity: its eve.dom handle (one proxy per handle, so a node read twice keys the same)"
  [x]
  (:h (core/meta-of x)))

;; ── hiccup headers: [tag-name id classes key attrs children ns sexp text alias-sexp] ────────────────────────────────
(defn- h-tag [h] (nth h 0))
(defn- h-id [h] (nth h 1))
(defn- h-classes [h] (nth h 2))
(defn- h-key [h] (nth h 3))
(defn- h-attrs [h] (nth h 4))
(defn- h-children [h] (nth h 5))
(defn- h-ns [h] (nth h 6))
(defn- h-sexp [h] (nth h 7))
(defn- h-text [h] (nth h 8))

(defn- make-key [tag k] [tag k])

(defn- h-create [parsed-tag attrs children ns sexp]
  (let [k (let [rk (get attrs :replicant/key)] (if (nil? rk) nil (make-key (nth parsed-tag 0) rk)))]
    [(nth parsed-tag 0) (nth parsed-tag 1) (nth parsed-tag 2) k attrs children ns sexp nil nil]))

(defn- h-create-text [text] [nil nil nil nil nil nil nil text text nil])

(defn- h-from-alias [alias hh]
  (when hh
    (-> hh
        (assoc 3 (or (h-key alias) (h-key hh)))
        (assoc 6 (h-ns alias))
        (assoc 7 (h-sexp hh))
        (assoc 9 (h-sexp alias)))))

;; ── vdom: [tag-name key classes attrs children child-ks async-unmount? sexp text unmount-id n-children] ────────────────
(defn- v-tag [v] (nth v 0))
(defn- v-key [v] (nth v 1))
(defn- v-classes [v] (nth v 2))
(defn- v-attrs [v] (nth v 3))
(defn- v-children [v] (nth v 4))
(defn- v-child-ks [v] (nth v 5))
(defn- v-async-unmount? [v] (nth v 6))
(defn- v-sexp [v] (nth v 7))
(defn- v-text [v] (nth v 8))
(defn- v-unmount-id [v] (nth v 9))
(defn- v-n-children [v] (nth v 10))

(def unmount-seq (volatile! 0))
(defn- v-mark-unmounting [v] (assoc v 9 (vswap! unmount-seq inc)))
(defn- v-create-text [text] [nil nil nil nil nil nil false text text nil nil])
(defn- v-from-hiccup [headers attrs children children-ks n-children]
  [(h-tag headers) (h-key headers) (h-classes headers) attrs children children-ks
   (boolean (get (h-attrs headers) :replicant/unmounting)) (h-sexp headers) nil nil n-children])

;; ── small helpers (the core fns these spell trip or are absent on this runtime) ───────────────────────────────────
(defn- keep* [f xs] (reduce (fn [acc x] (let [v (f x)] (if (nil? v) acc (conj acc v)))) [] xs))
(defn- qualified-kw? [x] (and (keyword? x) (not (nil? (namespace x)))))
(defn- blank->nil [s] (if (= "" s) nil s))
(defn- hiccup? [sexp] (and (vector? sexp) (keyword? (first sexp))))

;; ── hiccup ───────────────────────────────────────────────────────────────────────────────────────────────────────
;; §4.5: parse-tag result cache. Tags are interned keywords, finite per
;; app. Avoids per-render subs/split string allocations (audit P1).
(def ^:private parse-tag-cache (atom {}))

(defn parse-tag
  "[tag-name id classes] of a hiccup tag keyword: :div#main.a.b -> [\"div\" \"main\" (\"a\" \"b\")]; a namespaced
   tag (an alias) keeps its keyword"
  [tag]
  (or (get @parse-tag-cache tag)
      (let [ns (namespace tag)
        tag (name tag)
        id-index (let [i (clojure.string/index-of tag "#")] (if (and i (> i 0)) i nil))
        class-index (let [i (clojure.string/index-of tag ".")] (if (and i (> i 0)) i nil))
        t (cond id-index (subs tag 0 id-index) class-index (subs tag 0 class-index) :else tag)
        tag-name (if ns (keyword ns t) t)
        id (when id-index (if class-index (subs tag (inc id-index) class-index) (subs tag (inc id-index))))
        ;; a vector, not a seq: vdom nodes are scanned by the kernel's retire walker, which cannot read through a list
        classes (when class-index (vec (clojure.string/split (subs tag (inc class-index)) #"\.")))
        result [tag-name id classes]]
    (swap! parse-tag-cache assoc tag result)
    result)))

(defn get-hiccup-headers
  "the headers tuple of `sexp` (nil for nil/false; any other non-hiccup value a text node of its str)"
  [ns sexp]
  (when (and (not (nil? sexp)) (not (false? sexp)))
    (if (hiccup? sexp)
      (let [sym (first sexp)
            args (rest sexp)
            has-args? (map? (first args))
            attrs (if has-args? (first args) {})]
        (h-create (parse-tag sym) attrs (if has-args? (rest args) args) ns sexp))
      (h-create-text (str sexp)))))

(defn get-classes [classes]
  (cond
    (keyword? classes) [(name classes)]
    (symbol? classes) [(name classes)]
    (and (coll? classes) (empty? classes)) []
    (coll? classes) (keep* (fn [c] (when c (cond (keyword? c) (name c)
                                                 (symbol? c) (name c)
                                                 (string? c) (blank->nil (clojure.string/trim c)))))
                           classes)
    (string? classes) (keep* (fn [c] (blank->nil (clojure.string/trim c))) (clojure.string/split classes #" "))
    (nil? classes) []
    :else (throw (ex-info "class name is neither string, keyword, or a collection of those" {:classes classes}))))

(def skip-pixelize-attrs
  #{:animation-iteration-count :box-flex :box-flex-group :box-ordinal-group :column-count :fill-opacity :flex
    :flex-grow :flex-positive :flex-shrink :flex-negative :flex-order :font-weight :line-clamp :line-height :opacity
    :order :orphans :stop-opacity :stroke-dashoffset :stroke-opacity :stroke-width :tab-size :widows :z-index :zoom})

(defn explode-styles
  "a style attribute's text as a map of keyword keys and string values"
  [s]
  (reduce (fn [m kv]
            (let [parts (clojure.string/split kv #":")]
              (if (< (count parts) 2)
                m
                (assoc m (keyword (clojure.string/trim (nth parts 0))) (clojure.string/trim (nth parts 1))))))
          {}
          (clojure.string/split s #";")))

(defn get-style-val [attr v]
  (cond
    (number? v) (if (contains? skip-pixelize-attrs attr) (str v) (str v "px"))
    (keyword? v) (name v)
    :else v))

(defn prep-attrs [attrs id classes]
  ;; :classes as a vector, not a (concat …) seq: it is stored in the vdom, whose old versions the kernel's retire
  ;; walker scans — and it cannot read through a list (scan goes inconclusive, nothing is released)
  ;; P4: early-out when nothing to do (common case: no classes, no id, no special keys)
  (if (and (nil? (get attrs :class)) (empty? classes) (nil? id)
           (nil? (get attrs :replicant/mounting)) (nil? (get attrs :replicant/unmounting))
           (not (string? (get attrs :style))))
    attrs
    (let [classes (vec (concat (get-classes (get attrs :class)) classes))]
      (cond-> (dissoc attrs :class :replicant/mounting :replicant/unmounting)
        id (assoc :id id)
        (seq classes) (assoc :classes classes)
        (string? (get attrs :style)) (update :style explode-styles)))))

(defn get-attrs [headers] (prep-attrs (h-attrs headers) (h-id headers) (h-classes headers)))

(defn merge-attrs [attrs overrides]
  (cond-> (merge attrs (dissoc overrides :style))
    (or (get attrs :style) (get overrides :style))
    (update :style merge (get overrides :style))))

(defn get-mounting-attrs [headers]
  (let [mounting (get (h-attrs headers) :replicant/mounting)]
    (if mounting
      (let [h2 (update headers 4 merge-attrs mounting)]
        [(get-attrs headers) (prep-attrs (h-attrs h2) (h-id h2) (h-classes h2))])
      [(get-attrs headers)])))

(defn get-unmounting-attrs [vdom]
  (when (v-async-unmount? vdom)
    (-> (v-attrs vdom)
        (merge-attrs (get (nth (v-sexp vdom) 1) :replicant/unmounting))
        (prep-attrs nil (v-classes vdom)))))

(defn child-list?
  "a child that is a list of children: a seq (for, map results), or a vector that is no element — empty, or its first
   item no tag keyword — as Veil's app writes them ((vec hits), a line's token spans: MEASURED, read as one element they
   rendered as text)"
  [x]
  (or (seq? x) (and (vector? x) (or (= 0 (count x)) (not (keyword? (nth x 0)))))))

(defn flatten-seqs
  "xs with nested child lists (child-list?) spliced in"
  [xs]
  (reduce (fn [acc x] (if (child-list? x) (into acc (flatten-seqs x)) (conj acc x))) [] xs))

(defn get-children
  "the children of `headers` as headers (nil kept where a child is nil), seqs flattened, carrying `ns`"
  [headers ns]
  (when (not (get (h-attrs headers) :innerHTML))
    (mapv (fn [x] (when (not (nil? x)) (get-hiccup-headers ns x))) (flatten-seqs (h-children headers)))))

(defn get-children-ks
  "[children ks]: get-children, and the set of the children's keys"
  [headers ns]
  (reduce (fn [acc hiccup]
            (if (nil? hiccup)
              [(conj (nth acc 0) nil) (nth acc 1)]
              (let [hh (get-hiccup-headers ns hiccup)
                    k (h-key hh)]
                [(conj (nth acc 0) hh) (if k (conj (nth acc 1) k) (nth acc 1))])))
          [[] #{}]
          (flatten-seqs (h-children headers))))

;; ── events and life-cycle hooks ──────────────────────────────────────────────────────────────────────────────────
(def dispatch-fn (atom nil))

(defn set-dispatch!
  "the global dispatch: (f event-data handler-data) for every event handler and life-cycle hook that is data"
  [f]
  (reset! dispatch-fn f)
  nil)

(defn build-event-map [e]
  (let [node (if (nil? e) nil (j/get-prop e "target"))
        d (deref dispatch-fn)]
    (cond-> {:replicant/trigger :replicant.trigger/dom-event
             :replicant/dom-event e}
      node (assoc :replicant/node node)
      (fn? d) (assoc :replicant/dispatch d))))

(defn get-event-handler [handler event options]
  (let [d (deref dispatch-fn)
        ;; C5: upstream accepts vars holding fns; deref and treat like fn
        handler (if (and (var? handler) (fn? (deref handler))) (deref handler) handler)]
    (cond
      (fn? handler) (if (get options :replicant.event/wrap-handler?) (fn [e] (handler (build-event-map e))) handler)
      (fn? d) (fn [e] (d (assoc (build-event-map e) :replicant/js-event e) handler))
      (string? handler) handler
      :else (throw (ex-info "Cannot use non-function event handler when replicant.core/*dispatch* is not bound to a function"
                            {:event event :handler handler :dispatch d})))))

(defn get-life-cycle-hook [handler]
  (let [d (deref dispatch-fn)]
    (cond
      (fn? handler) handler
      (and handler (fn? d)) (fn [e] (d e handler))
      handler (throw (ex-info "Cannot use non-function life-cycle hook when replicant.core/*dispatch* is not bound to a function"
                              {:handler handler :dispatch d}))
      :else nil)))

(defn- r-call [renderer op] (get renderer op))

(defn call-hook [renderer hook-tuple]
  (let [hook (nth hook-tuple 0) k (nth hook-tuple 1) node (nth hook-tuple 2) new (nth hook-tuple 3)
        old (nth hook-tuple 4) details (nth hook-tuple 5 nil) life-cycle (nth hook-tuple 6 nil)
        f (get-life-cycle-hook hook)
        life-cycle (or life-cycle
                       (cond (nil? old) :replicant.life-cycle/mount
                             (nil? new) :replicant.life-cycle/unmount
                             :else :replicant.life-cycle/update))
        d (deref dispatch-fn)]
    (when (or (= :replicant/on-render k)
              (and (= k :replicant/on-mount) (= life-cycle :replicant.life-cycle/mount))
              (and (= k :replicant/on-unmount) (= life-cycle :replicant.life-cycle/unmount))
              (and (= k :replicant/on-update) (= life-cycle :replicant.life-cycle/update)))
      (f (cond-> {:replicant/trigger :replicant.trigger/life-cycle
                  :replicant/life-cycle life-cycle
                  :replicant/node node
                  :replicant/remember (fn [memory] ((r-call renderer :remember) node memory))}
           details (assoc :replicant/details details)
           (not= life-cycle :replicant.life-cycle/mount) (assoc :replicant/memory ((r-call renderer :recall) node))
           (fn? d) (assoc :replicant/dispatch d))))))

(def life-cycle-keys [:replicant/on-render :replicant/on-mount :replicant/on-unmount :replicant/on-update])

(defn register-hooks
  "the life-cycle hooks of `headers` (else `vdom`) on `node`, queued in impl to run after the render"
  ([impl node headers] (register-hooks impl node headers nil nil))
  ([impl node headers vdom] (register-hooks impl node headers vdom nil))
  ([impl node headers vdom details]
   (let [hooks (get impl :hooks)
         unmount-hooks (get impl :unmount-hooks)
         target (if headers (h-attrs headers) (v-attrs vdom))
         new-hooks (keep* (fn [lk] (let [hook (get target lk)] (when hook [lk hook]))) life-cycle-keys)
         nk (node-key node)]
     (when (and (get (deref unmount-hooks) nk) headers (empty? new-hooks))
       (vswap! unmount-hooks dissoc nk))
     (when (not (empty? new-hooks))
       (let [headers-sexp (when headers (h-sexp headers))
             vdom-sexp (when vdom (v-sexp vdom))
             new-hooks (mapv (fn [kh] [(nth kh 1) (nth kh 0) node headers-sexp vdom-sexp details]) new-hooks)
             new-unmount-hooks (mapv (fn [hk] [nk (conj hk :replicant.life-cycle/unmount)])
                                     (filterv (fn [hk] (contains? #{:replicant/on-render :replicant/on-unmount} (nth hk 1)))
                                              new-hooks))]
         (when (seq new-unmount-hooks) (vswap! unmount-hooks into new-unmount-hooks))
         (vswap! hooks into new-hooks))))))

(defn register-mount [impl node mounting-attrs attrs]
  (vswap! (get impl :mounts) conj [node mounting-attrs attrs]))

;; ── DOM operations ───────────────────────────────────────────────────────────────────────────────────────────────
(defn update-styles [renderer el new-styles old-styles]
  (let [new-ks (set (remove (fn [k] (nil? (get new-styles k))) (keys new-styles)))
        old-ks (set (keys old-styles))]
    (doseq [k (remove (fn [k] (contains? new-ks k)) old-ks)] ((r-call renderer :remove-style) el k))
    (doseq [k new-ks]
      (let [v (get new-styles k)]
        (when (not= v (get old-styles k))
          ((r-call renderer :set-style) el k (get-style-val k v)))))))

(defn update-classes [renderer el new-classes old-classes]
  (let [nc (set new-classes) oc (set old-classes)]
    (doseq [c (remove (fn [c] (contains? nc c)) old-classes)] ((r-call renderer :remove-class) el c))
    (doseq [c (remove (fn [c] (contains? oc c)) new-classes)] ((r-call renderer :add-class) el c))))

(defn get-event-handler-options [m]
  (reduce (fn [res k] (if (= "replicant.event" (namespace k)) (assoc res (name k) (get m k)) res))
          nil
          (keys (dissoc m :replicant.event/handler :replicant.event/wrap-handler?))))

(defn add-event-listeners [renderer el v]
  (doseq [e v]
    (let [event (key e) handler (val e)]
      (when (not (nil? handler))
        (if (and (map? handler) (get handler :replicant.event/handler))
          (let [eh (get-event-handler (get handler :replicant.event/handler) event handler)]
            (when eh ((r-call renderer :set-event-handler) el event eh (get-event-handler-options handler))))
          (let [h (get-event-handler handler event nil)]
            (when h ((r-call renderer :set-event-handler) el event h nil))))))))

(defn update-event-listeners [renderer el new-handlers old-handlers]
  ;; P6: early-out when handlers are identical (common case: no :on attr)
  (when-not (= new-handlers old-handlers)
    (doseq [event (into (set (keys new-handlers)) (keys old-handlers))]
    (let [new-handler (get new-handlers event)
          old-handler (get old-handlers event)
          old-opts (when (and (map? old-handler) (get old-handler :replicant.event/handler))
                     (let [o (get-event-handler-options old-handler)] (if (empty? o) nil o)))
          new-opts (when (and (map? new-handler) (get new-handler :replicant.event/handler))
                     (let [o (get-event-handler-options new-handler)] (if (empty? o) nil o)))]
      (when (and old-handler (or (nil? new-handler) (not= old-opts new-opts)))
        ((r-call renderer :remove-event-handler) el event old-opts))
      (when (and new-handler (not= new-handler old-handler))
        (if (and (map? new-handler) (get new-handler :replicant.event/handler))
          ((r-call renderer :set-event-handler) el event
           (get-event-handler (get new-handler :replicant.event/handler) event new-handler) new-opts)
          ((r-call renderer :set-event-handler) el event (get-event-handler new-handler event nil) nil)))))))

(def xlinkns "http://www.w3.org/1999/xlink")
(def xmlns "http://www.w3.org/XML/1998/namespace")

(defn stringify [x] (str (let [n (namespace x)] (if n (str n "/") "")) (name x)))

(defn set-attr-val [renderer el attr v]
  (let [an (name attr)]
    ((r-call renderer :set-attribute) el an
     (if (or (keyword? v) (symbol? v)) (stringify v) v)
     (cond (clojure.string/starts-with? an "xml:") {:ns xmlns}
           (clojure.string/starts-with? an "xlink:") {:ns xlinkns}
           :else {}))))

(defn update-attr [renderer el attr new old]
  (when (nil? (namespace attr))
    (case attr
      :style (update-styles renderer el (get new :style) (get old :style))
      :classes (update-classes renderer el (get new :classes) (get old :classes))
      :on (update-event-listeners renderer el (get new :on) (get old :on))
      (let [v (get new attr)]
        (if v
          (when (not= v (get old attr)) (set-attr-val renderer el attr v))
          ((r-call renderer :remove-attribute) el (name attr)))))))

(defn update-attributes [renderer el new-attrs old-attrs]
  (doseq [attr (into (set (keys new-attrs)) (keys old-attrs))]
    (update-attr renderer el attr new-attrs old-attrs)))

(defn reconcile-attributes [renderer el new-attrs old-attrs]
  (if (= new-attrs old-attrs)
    false
    (do (update-attributes renderer el new-attrs old-attrs) true)))

(defn set-styles [renderer el new-styles]
  (doseq [k (keys new-styles)]
    (let [v (get new-styles k)]
      (when v ((r-call renderer :set-style) el k (get-style-val k v))))))

(defn set-classes [renderer el new-classes]
  (doseq [c new-classes] ((r-call renderer :add-class) el c)))

(defn set-attr [renderer el attr new]
  (when (nil? (namespace attr))
    (case attr
      :style (set-styles renderer el (get new :style))
      :classes (set-classes renderer el (get new :classes))
      :on (add-event-listeners renderer el (get new :on))
      (set-attr-val renderer el attr (get new attr)))))

(defn set-attributes [renderer el new-attrs]
  (doseq [e (dissoc new-attrs :value :default-value)]
    (when (val e) (set-attr renderer el (key e) new-attrs)))
  (when (get new-attrs :value) (set-attr renderer el :value new-attrs))
  (when (get new-attrs :default-value) (set-attr renderer el :default-value new-attrs)))

;; ── aliases ──────────────────────────────────────────────────────────────────────────────────────────────────────
(def aliases-registry (atom {}))
(defn register-alias! "registers alias `k` (a namespaced keyword) as (f attrs children) -> hiccup" [k f]
  (swap! aliases-registry assoc k f) k)
(defn get-aliases "the registered aliases" [] (deref aliases-registry))

(defn render-default-alias [tag-name attrs children]
  [:div {:data-replicant-error (str "Undefined alias " tag-name)}
   (map (fn [child] (if (and (not (string? child)) (not (hiccup? child))) (pr-str child) child)) children)])

(defn add-classes [class-attr classes]
  (cond (coll? class-attr) (set (concat class-attr classes))
        (nil? class-attr) (set classes)
        :else (conj (set classes) class-attr)))

(defn get-alias-headers [impl headers]
  (let [tag-name (h-tag headers)]
    (when (qualified-kw? tag-name)
      (let [aliases (get impl :aliases)
            alias-data (get impl :alias-data)
            on-alias-exception (get impl :on-alias-exception)
            f (or (get aliases tag-name) (fn [a c] (render-default-alias tag-name a c)))
            id (h-id headers)
            classes (h-classes headers)
            attrs (h-attrs headers)
            attrs (cond-> attrs
                    id (update :id (fn [x] (or x id)))
                    (or (seq classes) (get attrs :class)) (update :class add-classes classes)
                    alias-data (assoc :replicant/alias-data alias-data))
            children (seq (flatten-seqs (h-children headers)))]
        (try
          (h-from-alias headers (get-hiccup-headers nil (f attrs children)))
          (catch :default e
            (or (when on-alias-exception (get-hiccup-headers nil (on-alias-exception e [tag-name attrs children])))
                (get-hiccup-headers nil [:div {:data-replicant-error "Alias threw exception"
                                               :data-replicant-exception (ex-message e)
                                               :data-replicant-sexp (pr-str (h-sexp headers))}]))))))))

(defn get-ns [headers]
  (when (not= "foreignObject" (h-tag headers))
    (or (h-ns headers) (when (= "svg" (h-tag headers)) "http://www.w3.org/2000/svg"))))

;; ── creating and reconciling ─────────────────────────────────────────────────────────────────────────────────────
(defn create-node
  "[dom-node vdom] for `headers`: the node made through the renderer, its life-cycle hooks and mount registered"
  [impl headers]
  (let [renderer (get impl :renderer)
        text (h-text headers)]
    (if (not (nil? text))
      [((r-call renderer :create-text-node) text) (v-create-text text)]
      (let [alias-headers (get-alias-headers impl headers)]
        (if alias-headers
          (let [r (create-node impl alias-headers)
                k (h-key alias-headers)]
            [(nth r 0) (v-from-hiccup headers (h-attrs headers) [(nth r 1)] (if k #{k} #{}) 1)])
          (let [tag-name (h-tag headers)
                ns (get-ns headers)
                node ((r-call renderer :create-element) tag-name (when ns {:ns ns}))
                ma (get-mounting-attrs headers)
                attrs (nth ma 0)
                mounting-attrs (nth ma 1 nil)
                _ (set-attributes renderer node (or mounting-attrs attrs))
                acc (reduce (fn [acc child-headers]
                              (if child-headers
                                (let [r (create-node impl child-headers)
                                      k (v-key (nth r 1))]
                                  ((r-call renderer :append-child) node (nth r 0))
                                  [(conj (nth acc 0) (nth r 1)) (if k (conj (nth acc 1) k) (nth acc 1)) (inc (nth acc 2))])
                                [(conj (nth acc 0) nil) (nth acc 1) (nth acc 2)]))
                            [[] #{} 0]
                            (get-children headers ns))]
            (register-hooks impl node headers)
            (when mounting-attrs (register-mount impl node mounting-attrs attrs))
            [node (v-from-hiccup headers attrs (nth acc 0) (nth acc 1) (nth acc 2))]))))))

(defn reusable? [headers vdom]
  (or (and (h-text headers) (v-text vdom))
      (and (= (h-key headers) (v-key vdom)) (= (h-tag headers) (v-tag vdom)))))

(defn same? [headers vdom]
  (and (= (h-key headers) (v-key vdom)) (= (h-tag headers) (v-tag vdom))))

(declare reconcile*)

(defn index-of
  "[coll-index dom-index] of the first x f accepts (nils count in the first, not the second), or [-1 -1]"
  [f xs]
  (loop [coll-n 0 dom-n 0 xs (seq xs)]
    (cond (nil? xs) [-1 -1]
          (nil? (first xs)) (recur (inc coll-n) dom-n (next xs))
          (f (first xs)) [coll-n dom-n]
          :else (recur (inc coll-n) (inc dom-n) (next xs)))))

(defn- insert-children [impl el children vdom]
  (let [renderer (get impl :renderer)]
    (reduce (fn [acc child]
              (if child
                (let [r (create-node impl child)]
                  ((r-call renderer :append-child) el (nth r 0))
                  [(conj (nth acc 0) (nth r 1)) (inc (nth acc 1))])
                [(conj (nth acc 0) nil) (nth acc 1)]))
            [vdom 0] children)))

(declare forget-node!)

(defn remove-child [impl unmounts el n vdom]
  (let [renderer (get impl :renderer)
        id (v-unmount-id vdom)]
    (if id
      (when (contains? unmounts id) vdom)
      (let [attrs (get-unmounting-attrs vdom)]
        (if attrs
          (let [vdom (v-mark-unmounting vdom)
                child ((r-call renderer :get-child) el n)]
            (update-attributes renderer child attrs (v-attrs vdom))
            (vswap! (get impl :unmounts) conj (v-unmount-id vdom))
            ((r-call renderer :on-transition-end) child
             (fn []
               (vswap! (get impl :unmounts) disj (v-unmount-id vdom))
               ((r-call renderer :remove-child) el child)
               (forget-node! impl child vdom)
               (let [hook (get (v-attrs vdom) :replicant/on-render)]
                 (when hook (call-hook renderer [hook :replicant/on-render child nil vdom])))
               renderer))
            vdom)
          (let [child ((r-call renderer :get-child) el n)]
            ((r-call renderer :remove-child) el child)
            (forget-node! impl child vdom)
            (register-hooks impl child nil vdom)
            nil))))))

(def move-node-details [:replicant/move-node])

(defn unchanged? [headers vdom]
  (= (when headers (h-sexp headers)) (when vdom (v-sexp vdom))))

(defn- move-nodes [impl el headers new-children vdom old-children n n-children]
  (let [renderer (get impl :renderer)
        oi (if (h-key headers) (index-of (fn [x] (same? headers x)) old-children) [-1 -1])
        ni (if (v-key vdom) (index-of (fn [x] (same? x vdom)) new-children) [-1 -1])
        o-idx (nth oi 0) o-dom-idx (nth oi 1)
        n-idx (nth ni 0) n-dom-idx (nth ni 1)]
    (if (< o-idx n-idx)
      (let [idx (inc (+ n n-dom-idx))
            child ((r-call renderer :get-child) el n)]
        (if (< idx n-children)
          ((r-call renderer :insert-before) el child ((r-call renderer :get-child) el idx))
          ((r-call renderer :append-child) el child))
        (register-hooks impl child (nth new-children n-idx) vdom move-node-details)
        [new-children
         ;; §4.4: vec (not lazy seq) — retire walker cannot scan lists
         (vec (concat (take n-idx (next old-children)) [(first old-children)] (drop (inc n-idx) old-children)))
         n
         (dec idx)
         nil])
      (let [idx (+ n o-dom-idx)
            child ((r-call renderer :get-child) el idx)
            corresponding-old-vdom (nth old-children o-idx)]
        ((r-call renderer :insert-before) el child ((r-call renderer :get-child) el n))
        (reconcile* impl el headers corresponding-old-vdom n)
        (when (unchanged? headers corresponding-old-vdom)
          (register-hooks impl child headers corresponding-old-vdom move-node-details))
        [(next new-children)
         ;; §4.4: vec (not lazy seq) — retire walker cannot scan lists
         (vec (concat (take o-idx old-children) (drop (inc o-idx) old-children)))
         (inc n)
         (inc (+ n o-idx))
         corresponding-old-vdom]))))

(defn insert-node [r el child n n-children]
  (if (<= n-children n)
    ((r-call r :append-child) el child)
    ((r-call r :insert-before) el child ((r-call r :get-child) el n))))

(defn update-children [impl el new-children new-ks old-children old-ks n-children]
  (let [r (get impl :renderer)
        unmounts (deref (get impl :unmounts))]
    (loop [new-c (seq new-children)
           old-c (seq old-children)
           n 0
           move-n 0
           n-children (or n-children 0)
           changed? false
           vdom []]
      (let [new-headers (first new-c)
            old-vdom (first old-c)
            new-empty? (nil? new-c)
            old-empty? (nil? old-c)
            new-nil? (nil? new-headers)
            old-nil? (nil? old-vdom)]
        (cond
          (and new-empty? old-empty?)
          [changed? vdom new-ks n-children]

          new-empty?
          (loop [children (seq old-c) vdom vdom n n n-children n-children]
            (cond
              (nil? children) [true vdom new-ks n-children]
              (nil? (first children)) (recur (next children) (conj vdom nil) n n-children)
              :else (let [pending (remove-child impl unmounts el n (first children))]
                      (if pending
                        (recur (next children) (conj vdom pending) (inc n) n-children)
                        (recur (next children) vdom n (dec n-children))))))

          old-empty?
          (let [r2 (insert-children impl el new-c vdom)]
            [true (nth r2 0) new-ks (+ n-children (nth r2 1))])

          (and new-nil? old-nil?)
          (recur (next new-c) (next old-c) n move-n n-children changed? (conj vdom nil))

          (and old-vdom (v-unmount-id old-vdom))
          (let [res (when (and new-headers (not (contains? old-ks (h-key new-headers))))
                      (let [res (create-node impl new-headers)]
                        (insert-node r el (nth res 0) n n-children)
                        res))
                child (when res (nth res 0))
                child-vdom (when res (nth res 1))]
            (if (contains? unmounts (v-unmount-id old-vdom))
              (cond
                new-nil? (recur (next new-c) (next old-c) (inc n) move-n n-children changed? (conj vdom old-vdom))
                child (recur (next new-c) (next old-c) (+ n 2) move-n (inc n-children) true
                             (conj (conj vdom child-vdom) old-vdom))
                :else (recur new-c (next old-c) (inc n) move-n n-children changed? (conj vdom old-vdom)))
              (cond
                new-nil? (recur (next new-c) (next old-c) n (dec move-n) (dec n-children) changed? (conj vdom nil))
                child (recur (next new-c) (next old-c) (inc n) move-n n-children true (conj vdom child-vdom))
                :else (recur new-c (next old-c) n (dec move-n) (dec n-children) changed? vdom))))

          new-nil?
          (if (contains? new-ks (v-key old-vdom))
            (recur (next new-c) old-c n move-n n-children true vdom)
            (let [unmounting-node (remove-child impl unmounts el n old-vdom)]
              (if unmounting-node
                (recur (next new-c) (next old-c) (inc n) move-n n-children true (conj vdom unmounting-node))
                (recur (next new-c) (next old-c) n move-n (dec n-children) true (conj vdom nil)))))

          (and old-vdom (reusable? new-headers old-vdom))
          (let [new-vdom (reconcile* impl el new-headers old-vdom n)
                node-unchanged? (unchanged? new-headers old-vdom)]
            (when (and node-unchanged? (< n move-n))
              (register-hooks impl ((r-call r :get-child) el n) new-headers old-vdom move-node-details))
            (recur (next new-c) (next old-c) (inc n) move-n n-children (or changed? (not node-unchanged?))
                   (conj vdom new-vdom)))

          (not (contains? old-ks (h-key new-headers)))
          (let [res (create-node impl new-headers)]
            (insert-node r el (nth res 0) n n-children)
            (recur (next new-c) (if (nil? old-vdom) (next old-c) old-c) (inc n) move-n (inc n-children) true
                   (conj vdom (nth res 1))))

          (or old-nil? (not (contains? new-ks (v-key old-vdom))))
          (if old-nil?
            (recur new-c (next old-c) n move-n n-children changed? vdom)
            (let [unmounting-node (remove-child impl unmounts el n old-vdom)]
              (if unmounting-node
                (recur new-c (next old-c) (inc n) move-n n-children true (conj vdom unmounting-node))
                (recur new-c (next old-c) n move-n (dec n-children) true vdom))))

          :else
          (let [m (move-nodes impl el new-headers new-c old-vdom old-c n n-children)
                vdom-node (nth m 4)]
            (recur (nth m 0) (nth m 1) (nth m 2) (nth m 3) n-children true (if vdom-node (conj vdom vdom-node) vdom))))))))

(defn reconcile* [impl el headers vdom index]
  (let [renderer (get impl :renderer)]
    (if (unchanged? headers vdom)
      vdom
      (let [alias-headers (get-alias-headers impl headers)]
        (cond
          alias-headers
          (let [vdom-child (first (v-children vdom))
                updated-vdom (if (reusable? alias-headers vdom-child)
                               (reconcile* impl el alias-headers vdom-child
                                           index)
                               (let [r (create-node impl alias-headers)]
                                 ((r-call renderer :replace-child) el (nth r 0)
                                                                   ((r-call renderer
                                                                             :get-child) el index))
                                 (nth r 1)))]
            (v-from-hiccup headers (h-attrs headers) [updated-vdom]
                           (let [k (v-key updated-vdom)]
                             (if k [k] nil))
                           1))

          (not= (h-text headers) (v-text vdom))
          (let [r (create-node impl headers)]
            ((r-call renderer :replace-child) el (nth r 0)
                                              ((r-call renderer :get-child) el
                                                                            index))
            (nth r 1))

          :else
          (let [child ((r-call renderer :get-child) el index)
                attrs (get-attrs headers)
                vdom-attrs (v-attrs vdom)
                attrs-changed? (reconcile-attributes renderer child attrs
                                                     vdom-attrs)
                inner-html? (boolean (get (h-attrs headers) :innerHTML))
                nk (if inner-html?
                     [nil nil]
                     (get-children-ks headers (get-ns headers)))
                new-children (nth nk 0)
                new-ks (nth nk 1)
                ;; NOTE: upstream replicant recreates the children of a contenteditable element on every
                ;; change (cjohansen/replicant#15: a live DOM under contenteditable can be mangled by the
                ;; user/browser outside replicant). vs.dom is a guest-side SHADOW document: the renderer is its
                ;; only writer, so the shadow can never be externally mangled, and page input is preventDefaulted
                ;; and re-driven through guest actions — the nuke only ever discarded a perfectly good child
                ;; diff (every keystroke recreated the whole editor subtree). Diff children normally.
                old (cond
                      inner-html? [nil nil 0]
                      :else
                      [(v-children vdom) (v-child-ks vdom) (v-n-children vdom)])
                uc (update-children impl child new-children new-ks (nth old 0)
                                    (nth old 1) (nth old 2))
                children-changed? (nth uc 0)
                attrs-changed? (or attrs-changed?
                                   (not= (get (h-attrs headers)
                                              :replicant/on-render)
                                         (get vdom-attrs :replicant/on-render)))]
            (register-hooks impl child headers vdom
                            (cond
                              (and attrs-changed? children-changed?)
                              [:replicant/updated-attrs
                               :replicant/updated-children]
                              attrs-changed? [:replicant/updated-attrs]
                              :else [:replicant/updated-children]))
            (v-from-hiccup headers attrs (nth uc 1) (nth uc 2) (nth uc 3))))))))

(defn perform-post-mount-update [renderer m]
  (update-attributes renderer (nth m 0) (nth m 2) (nth m 1)))

(defn get-hooks-to-call [impl]
  (let [renderer (get impl :renderer)
        unmount-hooks (get impl :unmount-hooks)
        potential-unmounts (deref unmount-hooks)
        hooks-to-call (deref (get impl :hooks))
        hooked (set (mapv (fn [h] (node-key (nth h 2))) hooks-to-call))
        unmounted (vec (remove (fn [nk] (or (contains? hooked nk)
                                            ((r-call renderer :attached?) (nth (get potential-unmounts nk) 2))))
                               (keys potential-unmounts)))]
    (when (seq unmounted)
      (vswap! unmount-hooks (fn [h] (apply dissoc h unmounted))))
    (into hooks-to-call (vals (select-keys potential-unmounts unmounted)))))

(defn reconcile
  "reconciles the DOM in `el` (through `renderer`) with `hiccup`, given the previous render's `vdom` (nil: none) and
   opts {:unmounts :unmount-hooks :aliases :alias-data :on-alias-exception}: {:hooks :vdom :unmounts :unmount-hooks}"
  ([renderer el hiccup] (reconcile renderer el hiccup nil nil))
  ([renderer el hiccup vdom] (reconcile renderer el hiccup vdom nil))
  ([renderer el hiccup vdom opts]
   (let [impl {:renderer renderer
               :hooks (volatile! [])
               :mounts (volatile! [])
               :unmount-hooks (or (get opts :unmount-hooks) (volatile! {}))
               :unmounts (or (get opts :unmounts) (volatile! #{}))
               :aliases (get opts :aliases)
               :alias-data (get opts :alias-data)
               :on-alias-exception (get opts :on-alias-exception)}
         vdom (if (seq? hiccup)
                (let [ck (get-children-ks (h-create [nil nil nil] nil hiccup nil nil) nil)]
                  (nth (update-children impl el (nth ck 0) (nth ck 1) vdom
                                        (set (keep* (fn [v] (when v (v-key v))) vdom)) (count vdom))
                       1))
                (let [headers (get-hiccup-headers nil hiccup)]
                  (if (and headers vdom (unchanged? headers (first vdom)) (= 1 (count vdom)))
                    vdom
                    (let [k (when headers (h-key headers))]
                      (nth (update-children impl el (when headers [headers]) (if k #{k} #{}) vdom
                                            (set (keep* (fn [v] (when v (v-key v))) vdom))
                                            (if (first vdom) 1 0))
                           1)))))
         hooks-to-call (get-hooks-to-call impl)
         mounts (deref (get impl :mounts))]
     (if (seq mounts)
       ((r-call renderer :next-frame)
        (fn []
          (doseq [m mounts] (perform-post-mount-update renderer m))
          (doseq [h hooks-to-call] (call-hook renderer h))))
       (doseq [h hooks-to-call] (call-hook renderer h)))
     {:hooks hooks-to-call :vdom vdom :unmounts (get impl :unmounts) :unmount-hooks (get impl :unmount-hooks)})))

;; ── renderers ────────────────────────────────────────────────────────────────────────────────────────────────────
(def memories (atom {}))

(defn forget-node!
  "removes the event handlers of removed node `node` (its vdom's :on) through the renderer: dom-renderer drops
   the vs.dom listener (-listeners) and the handler's memories entry. Called from remove-child's two removal
   paths — a node that goes through the async-unmount transition is forgotten when the transition ends and the
   node is really removed. The life-cycle [:memory id] entries are left alone: nothing in the tree uses
   :replicant/remember, and unmount hooks queued for this render still :recall them."
  [impl node vdom]
  (let [renderer (get impl :renderer)]
    (doseq [e (get (v-attrs vdom) :on)]
      (let [event (key e)
            handler (val e)
            opts (when (and (map? handler) (get handler :replicant.event/handler))
                   (let [o (get-event-handler-options handler)] (if (empty? o) nil o)))]
        ((r-call renderer :remove-event-handler) node event opts))))
  nil)

(defn- set-prop! [el k v] (j/set-prop! el k v))

(defn- set-attr!
  ([el attr v] (j/invoke el "setAttribute" attr (if (string? v) v (str v))))
  ([el attr v ns] (j/invoke el "setAttributeNS" ns attr (if (string? v) v (str v)))))

(defn- remove-attr! [el attr] (j/invoke el "removeAttribute" attr))

(defn dom-renderer
  "the IRender of replicant.dom over the page's own nodes (vs.dom over eve.dom: plain interop). An event's listener is
   one per node and event, added once: it calls the handler the last render remembered, so a re-render swaps the
   handler without a second listener, and removing the handler leaves the listener calling nothing"
  []
  (let [doc (fn [] (j/global "document"))]
    {:attached? (fn [el] (boolean (j/get-prop el "isConnected")))
     :create-text-node (fn [text] (j/invoke (doc) "createTextNode" text))
     :create-element (fn [tag-name options]
                       (if-let [ns (get options :ns)]
                         (j/invoke (doc) "createElementNS" ns tag-name)
                         (j/invoke (doc) "createElement" tag-name)))
     :set-style (fn [el style v] (j/invoke (j/get-prop el "style") "setProperty" (name style) (str v)))
     :remove-style (fn [el style] (j/invoke (j/get-prop el "style") "removeProperty" (name style)))
     :add-class (fn [el cn] (j/invoke (j/get-prop el "classList") "add" cn))
     :remove-class (fn [el cn] (j/invoke (j/get-prop el "classList") "remove" cn))
     :set-attribute (fn [el attr v opt]
                      (cond (= "innerHTML" attr) (set-prop! el "innerHTML" v)
                            (= "value" attr) (set-prop! el "value" v)
                            (= "default-value" attr) (set-attr! el "value" v)
                            (= "selected" attr) (set-prop! el "selected" v)
                            (= "default-selected" attr) (set-attr! el "selected" v)
                            (= "checked" attr) (set-prop! el "checked" v)
                            (= "default-checked" attr) (set-attr! el "checked" v)
                            (get opt :ns) (set-attr! el attr v (get opt :ns))
                            :else (set-attr! el attr v)))
     :remove-attribute (fn [el attr]
                         (cond (= "innerHTML" attr) (set-prop! el "innerHTML" "")
                               (= "value" attr) (set-prop! el "value" nil)
                               (= "default-value" attr) (remove-attr! el "value")
                               (= "selected" attr) (set-prop! el "selected" nil)
                               (= "default-selected" attr) (remove-attr! el "selected")
                               (= "checked" attr) (set-prop! el "checked" nil)
                               (= "default-checked" attr) (remove-attr! el "checked")
                               :else (remove-attr! el attr)))
     :set-event-handler (fn [el event handler opt]
                          (let [ev (name event)
                                k [(node-key el) ev]]
                            (when-not (get (deref memories) [:listener k])
                              (swap! memories assoc [:listener k] true)
                              (j/invoke el "addEventListener" ev
                                        (fn [e] (when-let [h (get (deref memories) [:handler k])] (h e)))
                                        (when opt (j/to-js opt))))
                            (swap! memories assoc [:handler k] handler)))
     :remove-event-handler (fn [el event opt]
                             (swap! memories dissoc [:handler [(node-key el) (name event)]]))
     :append-child (fn [el child] (j/invoke el "appendChild" child))
     :insert-before (fn [el child ref] (j/invoke el "insertBefore" child ref))
     :remove-child (fn [el child] (j/invoke el "removeChild" child))
     :on-transition-end (fn [el f] (j/invoke el "addEventListener" "transitionend" (fn [_] (f)) (j/to-js {:once true})))
     :replace-child (fn [el insert-child replace-child] (j/invoke el "replaceChild" insert-child replace-child))
     :remove-all-children (fn [el] (set-prop! el "textContent" ""))
     ;; childNodes crosses eve.dom as an array of node proxies, not a live NodeList: MEASURED 2026-12-04 on the
     ;; script.broker page (dev.script.broker, a re-render of #app): (j/invoke childNodes "item" idx) threw
     ;; `#js [{:vs-type "js.EveProxy" …}] ….item is not a function`; a NodeList (another host's) is still read by .item
     :get-child (fn [el idx]
                  (let [cs (j/get-prop el "childNodes")]
                    (if (j/js-array? cs) (nth (j/arr-items cs) idx nil) (j/invoke cs "item" idx))))
     :next-frame (fn [f] (dom/request-animation-frame! (fn [_] (dom/request-animation-frame! (fn [_] (f))))))
     :remember (fn [node memory] (swap! memories assoc [:memory (node-key node)] memory))
     :recall (fn [node] (get (deref memories) [:memory (node-key node)]))}))

(defn logging-renderer
  "`base` with every mutation recorded in the volatile `log` as [op args…] (nodes by their vs.dom id) — the tests'
   mutation log; reads (attached?, get-child, recall) are not recorded"
  [base log]
  (let [id (fn [x] (if-let [h (and (map? x) (core/meta-of x) (node-key x))] [:node h] x))
        rec (fn [op f] (fn [& args] (vswap! log conj (vec (cons op (map id args)))) (apply f args)))]
    (reduce (fn [r op] (if (contains? #{:attached? :get-child :recall :next-frame :on-transition-end} op)
                         r
                         (assoc r op (rec op (get base op)))))
            base
            (keys base))))

;; ── render (replicant.dom) ───────────────────────────────────────────────────────────────────────────────────────
(def state (atom {}))

(defn render
  "renders `hiccup` into DOM element `el` (a vs.dom handle — the page element a program reads by id, #app); a later render
   into the same el reconciles with the previous one. opts: {:aliases :alias-data :renderer} (:renderer: an IRender
   map, dom-renderer by default). Returns el."
  ([el hiccup] (render el hiccup nil))
  ([el hiccup opts]
   (let [k (node-key el)]
     (when (not (contains? (deref state) k))
       (j/set-prop! el "textContent" "")
       (swap! state assoc k {:renderer (or (get opts :renderer) (dom-renderer))
                             :unmounts (volatile! #{})
                             :unmount-hooks (volatile! {})
                             :rendering? false}))
     (let [st (get (deref state) k)]
       (if (get st :rendering?)
         (swap! state assoc-in [k :queued] hiccup)
         (do
           (swap! state assoc-in [k :rendering?] true)
           (let [aliases (or (get opts :aliases) (get-aliases))
                 res (try
                       (reconcile (get st :renderer) el hiccup (get st :current)
                                  {:unmounts (get st :unmounts) :unmount-hooks (get st :unmount-hooks)
                                   :aliases aliases :alias-data (get opts :alias-data)})
                       (catch :default e
                         (j/report-error "vs.replicant render" e)
                         nil))]
             (swap! state update k (fn [s] (cond-> (assoc s :rendering? false)
                                             res (assoc :current (get res :vdom)))))
             (let [pending (get (get (deref state) k) :queued)]
               (when (not (nil? pending))
                 (swap! state update k (fn [s] (dissoc s :queued)))
                 ;; C3: schedule on next frame (not synchronous recursion)
                 ;; so the browser can paint between renders.
                 (js/requestAnimationFrame (fn [] (render el pending opts))))))))))
   (dom/flush!)
   el))

(defn unmount
  "removes what render made in `el` (unmount hooks run) and forgets it"
  [el]
  (let [k (node-key el)
        rendering? (get (get (deref state) k) :rendering?)]
    (render el nil)
    (if rendering?
      ;; C4: a render is in flight; defer state cleanup until it completes
      ;; (mirrors upstream's rAF deferral). The render's completion will
      ;; process the queued nil, then we clean up.
      (js/requestAnimationFrame
        (fn []
          (when (not (get (get (deref state) k) :rendering?))
            (swap! state dissoc k))))
      (swap! state dissoc k)))
  nil)

;; ── render-to-string (replicant.string) ──────────────────────────────────────────────────────────────────────────
(def self-closing? #{"area" "audio" "base" "br" "col" "embed" "hr" "img" "input" "link" "meta" "param" "source" "track" "wbr"})

(defn escape-html [text]
  (-> (str text)
      (clojure.string/replace "&" "&amp;")
      (clojure.string/replace "<" "&lt;")
      (clojure.string/replace ">" "&gt;")
      (clojure.string/replace "\"" "&#39;")
      (clojure.string/replace "'" "&apos;")))

(defn- render-attrs-str [attrs]
  (apply str
         (map (fn [e]
                (let [k (key e) v0 (val e)]
                  (if (and (not (contains? #{:on :innerHTML} k)) v0 (nil? (namespace k)))
                    (let [v (if (keyword? v0) (name v0) v0)]
                      (case k
                        :classes (str " class=\"" (clojure.string/join " " (map escape-html v)) "\"")
                        :style (str " style=\""
                                    (clojure.string/join " " (keep* (fn [pe] (let [pv (get-style-val (key pe) (val pe))]
                                                                               (when pv (str (name (key pe)) ": " (escape-html pv) ";"))))
                                                                    v))
                                    "\"")
                        (let [num? (number? v)]
                          (if (or num? (and (string? v) (> (count v) 0)))
                            (str " " (name k) "=\"" (if num? v (escape-html v)) "\"")
                            (str " " (name k))))))
                    "")))
              attrs)))

(defn- expanded-headers [opt headers]
  (when (and (qualified-kw? (h-tag headers)) (nil? (get (get opt :aliases) (h-tag headers))))
    (throw (ex-info (str "Tried to expand undefined alias " (h-tag headers)) {:missing (h-tag headers)})))
  (let [aliased (get-alias-headers opt headers)]
    (if aliased (expanded-headers opt aliased) headers)))

(defn- render-node-str [headers opt]
  (let [headers (expanded-headers opt headers)
        text (h-text headers)]
    (if (not (nil? text))
      (escape-html text)
      (let [tag-name (h-tag headers)
            attrs (get-attrs headers)]
        (str "<" tag-name
             (if (and (= "svg" tag-name) (not (get attrs :xmlns))) " xmlns=\"http://www.w3.org/2000/svg\"" "")
             (render-attrs-str attrs) ">"
             (if (get attrs :innerHTML)
               (get attrs :innerHTML)
               (apply str (map (fn [c] (if c (render-node-str c opt) "")) (get-children headers (h-ns headers)))))
             (if (contains? self-closing? tag-name) "" (str "</" tag-name ">")))))))

(defn render-to-string
  "`hiccup` (a node or a seq of nodes) as HTML text; opts {:aliases :alias-data}"
  ([hiccup] (render-to-string hiccup nil))
  ([hiccup opts]
   (let [opt {:aliases (or (get opts :aliases) (get-aliases)) :alias-data (get opts :alias-data)}]
     (cond (hiccup? hiccup) (render-node-str (get-hiccup-headers nil hiccup) opt)
           (seq? hiccup) (apply str (map (fn [h] (render-node-str (get-hiccup-headers nil h) opt)) hiccup))
           :else (str hiccup)))))
