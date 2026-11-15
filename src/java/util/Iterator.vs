(ns java.util.Iterator
  "java.util.Iterator — the iterator the java.util collection shims answer (UP1 A6c; A6-CONTRACT.md §4), over a
   snapshot of the collection's elements: {:vs-type \"java.util.Iterator\" :items <vector> :pos <atom> :last <atom>
   :remove <fn of the element, or nil>}. next past the end is NoSuchElementException; remove before next, or twice,
   is IllegalStateException; remove with no remover is UnsupportedOperationException — as the JDK's iterators
   answer. java.util.Iterator/-over builds one over any elements (A6a may answer it for (.iterator coll) of a
   ValueScript collection)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.NoSuchElementException]))

(defn -over
  "an iterator over the vector items; remover (or nil) removes an element from the collection iterated"
  [items remover]
  (i/new-object "java.util.Iterator" {:items (vec items) :pos (atom 0) :last (atom -1) :remove remover}))

(defn -next [this]
  (let [k (deref (get this :pos))]
    (if (< k (count (get this :items)))
      (do (reset! (get this :pos) (+ k 1))
          (reset! (get this :last) k)
          (nth (get this :items) k))
      (i/throw! "java.util.NoSuchElementException" nil))))

(i/register-class! "java.util.Iterator"
  {:super "java.lang.Object"
   :interfaces []
   :methods
   {"hasNext" (fn [this] (< (deref (get this :pos)) (count (get this :items))))
    "next"    (fn [this] (-next this))
    "remove"  (fn [this]
                (let [r (get this :remove) k (deref (get this :last))]
                  (cond (nil? r) (i/throw! "java.lang.UnsupportedOperationException" "remove")
                        (< k 0) (i/throw! "java.lang.IllegalStateException" nil)
                        :else (do (r (nth (get this :items) k)) (reset! (get this :last) -1) nil))))
    "forEachRemaining" (fn [this f]
                         (loop []
                           (when (< (deref (get this :pos)) (count (get this :items)))
                             (let [x (-next this)] (if (fn? f) (f x) (i/invoke f "accept" x)))
                             (recur)))
                         nil)}})
