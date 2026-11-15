(ns clojure.lang.SeqIterator
  "clojure.lang.SeqIterator — the java.util.Iterator over a seq that a Clojure collection's .iterator returns
   (UP1 A6a; contract test/up1-conformance/A6-CONTRACT.md): mutable, its remaining seq in an atom; next past the
   end is java.util.NoSuchElementException, remove UnsupportedOperationException." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn iterator-of [coll] (i/new-object "clojure.lang.SeqIterator" {:rest (atom (seq coll))}))

(i/register-class! "clojure.lang.SeqIterator"
  {:super "java.lang.Object"
   :interfaces ["java.util.Iterator"]
   :ctor (fn [coll] (iterator-of coll))
   :methods {"hasNext" (fn [this] (some? (deref (get this :rest))))
             "next"    (fn [this]
                         (let [s (deref (get this :rest))]
                           (if (nil? s)
                             (i/throw! "java.util.NoSuchElementException" nil)
                             (do (reset! (get this :rest) (next s)) (first s)))))
             "remove"  (fn [this] (i/throw! "java.lang.UnsupportedOperationException" nil))
             "forEachRemaining" (fn [this f]
                                  (loop []
                                    (let [s (deref (get this :rest))]
                                      (if (nil? s)
                                        nil
                                        (do (reset! (get this :rest) (next s)) (f (first s)) (recur))))))}})
