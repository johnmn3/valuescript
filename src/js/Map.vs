(ns js.Map
  "js.Map — JavaScript's Map (CLJSJ; docs/cljs-compat/design.md §5): new Map() / new Map(entries); get, set (answers
   the map), has, delete (answers whether the key was there), clear, size, forEach (value, key, map), keys, values,
   entries (each an array, in insertion order — JavaScript's order; its iterators are arrays here, which a program
   seqs or loops over as it would the iterator). Keys compare as values do here (a box's identity is its own atom).
   Asked for by borkdude/reagami 562cf3d (vendor/cljs/reagami): `(def ref-registry (js/Map.))`. Computation, so a
   native shim — never the page's Map (a page object would cross for every get and set)." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn- st [m] (get m :vs-entries))   ;; an atom: {:m {key value} :ks [keys in insertion order]}

(defn- put [s k v] (if (contains? (:m s) k) (assoc-in s [:m k] v) {:m (assoc (:m s) k v) :ks (conj (:ks s) k)}))
(defn- del [s k] (if (contains? (:m s) k) {:m (dissoc (:m s) k) :ks (vec (remove (fn [x] (= x k)) (:ks s)))} s))

(defn make
  "a fresh Map holding the [key value] pairs of `init` (any seqable of pairs, or nil)"
  [init]
  (let [m (assoc (j/make-box "js.Map" []) :vs-entries (atom {:m {} :ks []}))]
    (doseq [kv (if (nil? init) [] init)]
      (swap! (st m) put (nth kv 0) (nth kv 1 nil)))
    m))

(j/register-class! "js.Map"
  {:super "js.Object"
   :methods {"get" (fn [m k] (get (:m (deref (st m))) k))
             "set" (fn [m k v] (swap! (st m) put k v) m)
             "has" (fn [m k] (contains? (:m (deref (st m))) k))
             "delete" (fn [m k] (let [had (contains? (:m (deref (st m))) k)] (swap! (st m) del k) had))
             "clear" (fn [m] (reset! (st m) {:m {} :ks []}) nil)
             "forEach" (fn [m f] (let [s (deref (st m))] (doseq [k (:ks s)] (j/call-flex f [(get (:m s) k) k m]))) nil)
             "keys" (fn [m] (j/array-of (:ks (deref (st m)))))
             "values" (fn [m] (let [s (deref (st m))] (j/array-of (map (fn [k] (get (:m s) k)) (:ks s)))))
             "entries" (fn [m] (let [s (deref (st m))] (j/array-of (map (fn [k] (j/array-of [k (get (:m s) k)])) (:ks s)))))
             "toString" (fn [m] "[object Map]")}
   :getters {"size" (fn [m] (count (:ks (deref (st m)))))}})

(def ctor
  (j/register-global! "Map"
    (j/make-ctor "js.Map" (fn [& a] (make (first a))) nil [])))
