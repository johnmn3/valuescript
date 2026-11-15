(ns veil.facet
  "Facet system — composable, lazily-computed configuration.

   Port of CM6's Facet/StateField/Compartment/Configuration.
   Facets are labeled values derived from multiple extension inputs.
   StateFields are persistent per-transaction state.

   Phase 3 of the Veil code editor." {:vs/lang true}
  (:require [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]))

;; ── Facet definition ───────────────────────────────────────────────

(def ^:private next-facet-id (atom 0))

(defn define-facet
  "Define a new facet.
   combine: (fn [inputs] output) — reduce all inputs to one value.
   opts: {:compare-input fn, :compare fn, :static bool}"
  ([combine] (define-facet combine {}))
  ([combine opts]
   (let [id (swap! next-facet-id inc)]
     {:type :facet
      :id id
      :combine combine
      :compare-input (or (:compare-input opts) =)
      :compare (or (:compare opts) =)
      :default (combine [])
      :static (boolean (:static opts))})))

;; ── Facet providers ────────────────────────────────────────────────

(defn facet-of
  "Provide a static value for a facet."
  [facet value]
  {:type :facet-provider
   :facet facet
   :mode :static
   :value value})

(defn facet-compute
  "Provide a dynamic value for a facet, recomputed when deps change.
   deps: vector of dep keys (:doc, :selection, or a StateField).
   f: (fn [state] input-value)"
  [facet deps f]
  {:type :facet-provider
   :facet facet
   :mode :dynamic
   :deps deps
   :compute f})

;; ── StateField ─────────────────────────────────────────────────────

(def ^:private next-field-id (atom 0))

(defn define-field
  "Define a state field.
   create: (fn [state] initial-value)
   update: (fn [value transaction] new-value)
   opts: {:provide (fn [field] [facet-providers...])}"
  [create update-fn & [opts]]
  (let [id (swap! next-field-id inc)]
    {:type :state-field
     :id id
     :create create
     :update update-fn
     :provide (:provide opts)}))

;; ── Compartment ────────────────────────────────────────────────────

(def ^:private next-comp-id (atom 0))

(defn compartment
  "Create a new compartment for dynamic extension reconfiguration."
  []
  (let [id (swap! next-comp-id inc)]
    {:type :compartment :id id}))

(defn compartment-of
  "Wrap an extension in a compartment."
  [comp ext]
  {:type :compartment-instance :compartment comp :extension ext})

;; ── Extension flattening ───────────────────────────────────────────

(defn- flatten-ext
  "Recursively flatten an extension into a flat list of providers + fields."
  [ext result]
  (cond
    (nil? ext) result
    (vector? ext) (reduce (fn [acc elem] (flatten-ext elem acc)) result ext)
    (= :facet-provider (:type ext)) (conj result ext)
    (= :state-field (:type ext))
    (let [with-field (conj result ext)]
      ;; Also flatten any providers from :provide
      (if (:provide ext)
        (reduce (fn [acc2 prov] (flatten-ext prov acc2))
                with-field
                ((:provide ext) ext))
        with-field))
    (= :compartment-instance (:type ext))
    (flatten-ext (:extension ext) result)
    ;; Extension object with :extension key
    (:extension ext)
    (flatten-ext (:extension ext) result)
    :else result))

;; ── Configuration ──────────────────────────────────────────────────

(defn resolve-config
  "Resolve a vector of extensions into a Configuration.
   Returns {:fields [...] :providers [...] :facet-values {facet-id → value}}"
  [extensions]
  (let [flat (flatten-ext extensions [])
        ;; Separate fields and providers
        fields (loop [i 0 fs []]
                 (if (>= i (count flat))
                   fs
                   (let [e (nth flat i)]
                     (recur (inc i)
                            (if (= :state-field (:type e))
                              (conj fs e)
                              fs)))))
        providers (loop [i 0 ps []]
                    (if (>= i (count flat))
                      ps
                      (let [e (nth flat i)]
                        (recur (inc i)
                               (if (= :facet-provider (:type e))
                                 (conj ps e)
                                 ps)))))
        ;; Group providers by facet id
        by-facet (reduce (fn [m p]
                           (let [fid (:id (:facet p))
                                 existing (or (get m fid) [])]
                             (assoc m fid (conj existing p))))
                         {}
                         providers)]
    {:type :configuration
     :fields fields
     :providers providers
     :by-facet by-facet}))

(defn facet-value
  "Get the resolved value of a facet from a state.
   state must have :config (Configuration) and :values (field values map)."
  [state facet]
  (let [config (:config state)]
    (if (nil? config)
      (:default facet)
      (let [providers (get (:by-facet config) (:id facet))
            inputs (if (nil? providers)
                     []
                     (loop [i 0 result []]
                       (if (>= i (count providers))
                         result
                         (let [p (nth providers i)
                               v (case (:mode p)
                                   :static (:value p)
                                   :dynamic ((:compute p) state)
                                   nil)]
                           (recur (inc i) (conj result v))))))]
        ((:combine facet) inputs)))))

;; ── State with config ──────────────────────────────────────────────

(defn create-configured-state
  "Create an EditorState with resolved extensions.
   doc: string or IText. extensions: vector of extensions."
  ([doc-or-str extensions]
   (create-configured-state doc-or-str extensions nil))
  ([doc-or-str extensions selection]
   ;; a document is told by its shape (veil.state/create-state: a :-led string
   ;; is a keyword on this runtime)
   (let [doc (if (or (t/leaf? doc-or-str) (t/node? doc-or-str))
               doc-or-str
               (t/text-from-string doc-or-str))
         config (resolve-config extensions)
         base-state {:type :editor-state
                     :doc doc
                     :selection (or selection (sel/cursor 0))
                     :config config
                     :values {}}
         ;; Initialize field values
         field-values (reduce
                        (fn [m field]
                          (assoc m (:id field) ((:create field) base-state)))
                        {}
                        (:fields config))]
     (assoc base-state :values field-values))))

(defn update-configured-state
  "Apply a transaction to a configured state. Updates field values."
  [state tr]
  (let [config (:config state)
        changes (:changes tr)
        is-id (and (= (:old-length changes) (:new-length changes))
                   (let [secs (:sections changes)]
                     (and (= 2 (count secs)) (= -1 (nth secs 1)))))
        new-doc (if is-id
                  (:doc state)
                  (cs/apply-changeset changes (:doc state)))
        new-sel (if (:selection tr)
                  (:selection tr)
                  (sel/selection-map (:selection state) changes))
        ;; Update field values
        new-values (if (nil? config)
                     (:values state)
                     (reduce
                       (fn [m field]
                         (let [old-val (get (:values state) (:id field))
                               new-val ((:update field) old-val tr)]
                           (assoc m (:id field) new-val)))
                       {}
                       (:fields config)))]
    (assoc state
      :doc new-doc
      :selection new-sel
      :values new-values)))

(defn field-value
  "Get the current value of a StateField from the state."
  [state field]
  (get (:values state) (:id field)))
