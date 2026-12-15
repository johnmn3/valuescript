(ns java.util.Hashtable
  "java.util.Hashtable — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): java.util.AbstractMap's Map methods (a mutable
   map in an atom, insertion-order iteration) refusing a nil key or value with NullPointerException, plus the
   legacy keys / elements (Enumerations) and contains(value). java.util.Properties extends it." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractMap :as am]
            [java.util.Enumeration :as en]))

(defn -nn [x] (when (nil? x) (i/throw! "java.lang.NullPointerException" nil)) x)
(defn -m [mname] (get am/-methods mname))

(def -methods
  (merge am/-methods
         {"get"           (fn [this k] ((-m "get") this (-nn k)))
          "containsKey"   (fn [this k] ((-m "containsKey") this (-nn k)))
          "containsValue" (fn [this v] ((-m "containsValue") this (-nn v)))
          "contains"      (fn [this v] ((-m "containsValue") this (-nn v)))
          "put"           (fn [this k v] ((-m "put") this (-nn k) (-nn v)))
          "putIfAbsent"   (fn [this k v] ((-m "putIfAbsent") this (-nn k) (-nn v)))
          "remove"        (fn ([this k] ((-m "remove") this (-nn k))) ([this k v] ((-m "remove") this (-nn k) v)))
          "keys"          (fn [this] (en/-over (mapv first (am/-entries (am/-st this)))))
          "elements"      (fn [this] (en/-over (mapv second (am/-entries (am/-st this)))))}))

(defn -ctor [fqcn]
  (fn
    ([] (am/-new fqcn false nil))
    ([x] (if (number? x)
           (if (< x 0) (i/throw! "java.lang.IllegalArgumentException" (str "Illegal Capacity: " x)) (am/-new fqcn false nil))
           (let [m (am/-new fqcn false nil)]
             (doseq [e (or (am/-as-entries x) (i/throw! "java.lang.NullPointerException" nil))]
               ((get -methods "put") m (first e) (second e)))
             m)))
    ([capacity load] (am/-new fqcn false nil))))

(i/register-class! "java.util.Hashtable"
  {:super "java.util.Dictionary"
   :interfaces ["java.util.Map" "java.lang.Cloneable" "java.io.Serializable"]
   :ctor (-ctor "java.util.Hashtable")
   :methods -methods})
