(ns js.Object
  "js.Object — JavaScript's Object (CLJSJ; docs/cljs-compat/design.md §5): the constructor, the statics programs call
   (assign, keys, values, entries, fromEntries, is, freeze, isFrozen, create, getPrototypeOf, hasOwn,
   defineProperty's value form) and Object.prototype's hasOwnProperty / toString / valueOf. Own properties are a box's
   (vs.cljs); freeze is the identity (recorded: a frozen object stays writable)." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn- arg [args k] (nth args k nil))

(defn assign [target & sources]
  (doseq [s sources]
    (when (not (nil? s))
      (doseq [k (j/own-keys s)] (j/set-prop! target k (j/get-prop s k)))))
  target)

(defn- same-value? [a b]
  (cond (and (j/nan? a) (j/nan? b)) true
        (and (number? a) (number? b)) (== a b)
        (and (map? a) (map? b) (contains? a :vs-props)) (identical? (get a :vs-props) (get b :vs-props))
        :else (= a b)))

(j/register-class! "js.Object"
  {:methods {"hasOwnProperty" (fn [o k] (and (j/box? o) (contains? (j/-props o) (j/to-str k))))
             "toString" (fn [o] (str "[object " (if (j/box? o) (subs (j/class-of o) 3) "Object") "]"))
             "valueOf" (fn [o] o)
             "propertyIsEnumerable" (fn [o k] (and (j/box? o) (contains? (j/-props o) (j/to-str k))))}})

(def ctor
  (j/register-global! "Object"
    (let [mk (fn [& a] (if (or (empty? a) (nil? (first a))) (j/make-object) (first a)))]
      (j/make-ctor "js.Object" mk mk
                   [["assign" (fn [& a] (apply assign (first a) (rest a)))]
                    ["keys" (fn [& a] (j/array-of (j/own-keys (arg a 0))))]
                    ["values" (fn [& a] (let [o (arg a 0)] (j/array-of (map (fn [k] (j/get-prop o k)) (j/own-keys o)))))]
                    ["entries" (fn [& a] (let [o (arg a 0)] (j/array-of (map (fn [k] (j/array-of [k (j/get-prop o k)])) (j/own-keys o)))))]
                    ["fromEntries" (fn [& a] (j/make-object (vec (map (fn [e] [(j/to-str (nth e 0)) (nth e 1)]) (arg a 0)))))]
                    ["is" (fn [& a] (same-value? (arg a 0) (arg a 1)))]
                    ["freeze" (fn [& a] (arg a 0))]
                    ["isFrozen" (fn [& a] false)]
                    ["seal" (fn [& a] (arg a 0))]
                    ["create" (fn [& a] (j/make-object))]
                    ["getPrototypeOf" (fn [& a] nil)]
                    ["hasOwn" (fn [& a] (let [o (arg a 0)] (and (j/box? o) (contains? (j/-props o) (j/to-str (arg a 1))))))]
                    ["defineProperty" (fn [& a] (let [o (arg a 0) d (arg a 2)]
                                                  (when (and (j/box? d) (j/has-prop? "value" d))
                                                    (j/set-prop! o (j/to-str (arg a 1)) (j/get-prop d "value")))
                                                  o))]
                    ["getOwnPropertyNames" (fn [& a] (j/array-of (j/own-keys (arg a 0))))]]))))
