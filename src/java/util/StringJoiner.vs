(ns java.util.StringJoiner
  "java.util.StringJoiner — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): mutable (the parts in an atom) —
   add, toString (prefix + parts joined by the delimiter + suffix, or the empty value when nothing was added),
   length, setEmptyValue, merge." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]
            [java.util.AbstractCollection :as ac]))

(defn -st [this] (deref (get this :state)))

(defn -text [this]
  (let [st (-st this)]
    (if (and (empty? (get st :parts)) (not (nil? (get st :empty))))
      (get st :empty)
      (str (get st :prefix) (cs/join (get st :delim) (get st :parts)) (get st :suffix)))))

(i/register-class! "java.util.StringJoiner"
  {:super "java.lang.Object"
   :interfaces []
   :ctor (fn
           ([delim] (i/new-object "java.util.StringJoiner"
                                  {:state (atom {:delim (str delim) :prefix "" :suffix "" :parts [] :empty nil})}))
           ([delim prefix suffix]
            (i/new-object "java.util.StringJoiner"
                          {:state (atom {:delim (str delim) :prefix (str prefix) :suffix (str suffix) :parts [] :empty nil})})))
   :methods
   {"add"           (fn [this s] (swap! (get this :state) (fn [st] (assoc st :parts (conj (get st :parts) (ac/-java-str s))))) this)
    "toString"      (fn [this] (-text this))
    "length"        (fn [this] (count (-text this)))
    "setEmptyValue" (fn [this s]
                      (when (nil? s) (i/throw! "java.lang.NullPointerException" "The empty value must not be null"))
                      (swap! (get this :state) (fn [st] (assoc st :empty (str s))))
                      this)
    "merge"         (fn [this other]
                      (let [o (-st other)]
                        (when (not (empty? (get o :parts)))
                          (swap! (get this :state)
                                 (fn [st] (assoc st :parts (conj (get st :parts) (cs/join (get o :delim) (get o :parts)))))))
                        this))}})
