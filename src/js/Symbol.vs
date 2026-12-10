(ns js.Symbol
  "js.Symbol — JavaScript's Symbol (CLJSJ; docs/cljs-compat/design.md §5): Symbol(description) makes a fresh box,
   equal to no other symbol, usable as a property key (by identity: its own description string is not the key);
   Symbol.for keeps one symbol per key; the well-known symbols (iterator, asyncIterator, toStringTag, hasInstance)
   are boxes too." {:vs/lang true}
  (:require [vs.cljs :as j]))

(def -seq (atom 0))
(def -registry (atom {}))

(defn make [desc]
  (let [id (swap! -seq inc)]
    (assoc (j/make-box "js.Symbol" [["description" desc]]) :vs-symbol id)))

(j/register-class! "js.Symbol"
  {:super "js.Object"
   :methods {"toString" (fn [s] (str "Symbol(" (or (j/get-prop s "description") "") ")"))}})

(def ctor
  (j/register-global! "Symbol"
    (j/make-ctor "js.Symbol"
                 nil
                 (fn [& a] (make (if (empty? a) nil (j/to-str (first a)))))
                 [["for" (fn [& a] (let [k (j/to-str (first a)) hit (get (deref -registry) k)]
                                     (if hit hit (let [s (make k)] (swap! -registry assoc k s) s))))]
                  ["iterator" (make "Symbol.iterator")]
                  ["asyncIterator" (make "Symbol.asyncIterator")]
                  ["toStringTag" (make "Symbol.toStringTag")]
                  ["hasInstance" (make "Symbol.hasInstance")]])))
