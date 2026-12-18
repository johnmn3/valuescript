(ns java.util.Enumeration
  "java.util.Enumeration — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): the legacy iterator Hashtable.keys /
   elements, Properties.propertyNames and Collections/enumeration answer, over a snapshot of the elements:
   {:vs-type \"java.util.Enumeration\" :items <vector> :pos <atom>}; nextElement past the end is
   NoSuchElementException." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.Iterator :as it]
            [java.util.NoSuchElementException]))

(defn -over [items]
  (i/new-object "java.util.Enumeration" {:items (vec items) :pos (atom 0)}))

(i/register-class! "java.util.Enumeration"
  {:super "java.lang.Object"
   :interfaces []
   :methods
   {"hasMoreElements" (fn [this] (< (deref (get this :pos)) (count (get this :items))))
    "nextElement"     (fn [this]
                        (let [k (deref (get this :pos))]
                          (if (< k (count (get this :items)))
                            (do (reset! (get this :pos) (+ k 1)) (nth (get this :items) k))
                            (i/throw! "java.util.NoSuchElementException" nil))))
    "asIterator"      (fn [this] (it/-over (subvec (get this :items) (deref (get this :pos))) nil))}})
