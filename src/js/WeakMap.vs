(ns js.WeakMap
  "js.WeakMap — JavaScript's WeakMap (CLJSJ; docs/cljs-compat/design.md §5): new WeakMap() / new WeakMap(entries),
   get, set (answers the map), has, delete (answers whether the key was there). A key must be an object — a box, a
   DOM node's handle, a function, a collection; a primitive (nil, a boolean, a number, a string) is the TypeError
   JavaScript throws. Keys compare as values do here: a DOM node's handle names its node (vs.dom), a box's identity
   is its own atom. Asked for by replicant.dom (replicant 2026.07.1): `(def memories (js/WeakMap.))`, the life-cycle
   memory of a rendered node, read with (.get memories node) and written with (.set memories node memory).
   Not carried: weakness — an entry lives as long as its map (this runtime has no collector that could observe a key's
   reachability); a page that renders for hours keeps the memory of every node it ever remembered." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn- entries [m] (get m :vs-entries))

(defn- key-ok? [k]
  (not (or (nil? k) (boolean? k) (number? k) (string? k) (keyword? k))))

(defn- check-key! [k]
  (when (not (key-ok? k))
    (j/throw-type-error! "Invalid value used as weak map key")))

(defn make
  "a fresh WeakMap holding the [key value] pairs of `init` (any seqable of pairs, or nil)"
  [init]
  (let [m (assoc (j/make-box "js.WeakMap" []) :vs-entries (atom {}))]
    (doseq [kv (if (nil? init) [] init)]
      (check-key! (nth kv 0))
      (swap! (entries m) assoc (nth kv 0) (nth kv 1 nil)))
    m))

(j/register-class! "js.WeakMap"
  {:super "js.Object"
   :methods {"get" (fn [m k] (get (deref (entries m)) k))
             "set" (fn [m k v] (check-key! k) (swap! (entries m) assoc k v) m)
             "has" (fn [m k] (contains? (deref (entries m)) k))
             "delete" (fn [m k] (let [had (contains? (deref (entries m)) k)]
                                  (swap! (entries m) dissoc k)
                                  had))
             "toString" (fn [m] "[object WeakMap]")}})

(def ctor
  (j/register-global! "WeakMap"
    (j/make-ctor "js.WeakMap" (fn [& a] (make (first a))) nil [])))
