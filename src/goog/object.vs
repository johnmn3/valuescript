(ns goog.object
  "goog.object — the Closure Library's object helpers CLJS code calls (CLJSJ; docs/cljs-compat/design.md §5), over
   vs.cljs's property access: get, set, getValueByKeys, containsKey, getKeys, getValues, forEach, remove, clone,
   extend, isEmpty, getCount, create." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn get
  ([o k] (get o k nil))
  ([o k not-found] (if (and (not (nil? o)) (j/has-prop? (j/to-str k) o)) (j/get-prop o (j/to-str k)) not-found)))
(defn set [o k v] (j/set-prop! o (j/to-str k) v) nil)
(defn getValueByKeys [o & ks] (reduce (fn [x k] (if (nil? x) nil (j/get-prop x (j/to-str k)))) o ks))
(defn containsKey [o k] (j/has-prop? (j/to-str k) o))
(defn getKeys [o] (j/array-of (j/own-keys o)))
(defn getValues [o] (j/array-of (map (fn [k] (j/get-prop o k)) (j/own-keys o))))
(defn forEach [o f] (doseq [k (j/own-keys o)] (j/call-flex f [(j/get-prop o k) k o])) nil)
(defn remove [o k] (let [had (j/has-prop? (j/to-str k) o)] (j/delete-prop! o (j/to-str k)) had))
(defn clone [o] (j/make-object (vec (map (fn [k] [k (j/get-prop o k)]) (j/own-keys o)))))
(defn extend [target & sources]
  (doseq [s sources] (doseq [k (j/own-keys s)] (j/set-prop! target k (j/get-prop s k)))) nil)
(defn isEmpty [o] (empty? (j/own-keys o)))
(defn getCount [o] (count (j/own-keys o)))
(defn create [& kvs] (j/make-object (vec (map (fn [p] [(j/to-str (first p)) (second p)]) (partition 2 kvs)))))
