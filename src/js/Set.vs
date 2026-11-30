(ns js.Set
  "js.Set — JavaScript's Set (CLJSJ; docs/cljs-compat/design.md §5): new Set() / new Set(values); add (answers the
   set), has, delete (answers whether the value was there), clear, size, forEach (value, value, set), values, keys
   (the same) and entries ([v v] pairs), each an array in insertion order — JavaScript's order. Values compare as
   values do here. Asked for by borkdude/reagami 562cf3d (vendor/cljs/reagami): `(def properties (js/Set. [\"checked\"
   …]))`. Computation, so a native shim — never the page's Set." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn- st [s] (get s :vs-entries))   ;; an atom: {:in #{values} :vs [values in insertion order]}

(defn- put [s v] (if (contains? (:in s) v) s {:in (conj (:in s) v) :vs (conj (:vs s) v)}))
(defn- del [s v] (if (contains? (:in s) v) {:in (disj (:in s) v) :vs (vec (remove (fn [x] (= x v)) (:vs s)))} s))

(defn make
  "a fresh Set holding the values of `init` (any seqable, or nil)"
  [init]
  (let [s (assoc (j/make-box "js.Set" []) :vs-entries (atom {:in #{} :vs []}))]
    (doseq [v (if (nil? init) [] init)] (swap! (st s) put v))
    s))

(j/register-class! "js.Set"
  {:super "js.Object"
   :methods {"add" (fn [s v] (swap! (st s) put v) s)
             "has" (fn [s v] (contains? (:in (deref (st s))) v))
             "delete" (fn [s v] (let [had (contains? (:in (deref (st s))) v)] (swap! (st s) del v) had))
             "clear" (fn [s] (reset! (st s) {:in #{} :vs []}) nil)
             "forEach" (fn [s f] (doseq [v (:vs (deref (st s)))] (j/call-flex f [v v s])) nil)
             "values" (fn [s] (j/array-of (:vs (deref (st s)))))
             "keys" (fn [s] (j/array-of (:vs (deref (st s)))))
             "entries" (fn [s] (j/array-of (map (fn [v] (j/array-of [v v])) (:vs (deref (st s))))))
             "toString" (fn [s] "[object Set]")}
   :getters {"size" (fn [s] (count (:vs (deref (st s)))))}})

(def ctor
  (j/register-global! "Set"
    (j/make-ctor "js.Set" (fn [& a] (make (first a))) nil [])))
