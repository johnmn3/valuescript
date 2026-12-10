(ns js.console
  "js.console — JavaScript's console (CLJSJ; docs/cljs-compat/design.md §5): log, info, debug, warn, error, group,
   groupEnd, table, trace, assert — each line written to stdout with println (the program's output stream; under the
   DOM host the page shows it in the browser's console). Arguments are joined with spaces, each as console.log
   writes it: a string as itself, anything else its JavaScript string form." {:vs/lang true}
  (:require [vs.cljs :as j]))

(def -depth (atom 0))

(defn- show [x]
  (cond (string? x) x
        (or (j/box? x) (vector? x) (number? x)) (j/to-str x)
        (nil? x) "null"
        :else (pr-str x)))

(defn- write [prefix args]
  (println (str (apply str (repeat (* 2 (deref -depth)) " ")) prefix (clojure.string/join " " (map (fn [x] (show x)) args))))
  nil)

(def console
  (j/register-global! "console"
    (j/make-box "js.Console"
      [["log" (fn [& a] (write "" a))]
       ["info" (fn [& a] (write "" a))]
       ["debug" (fn [& a] (write "" a))]
       ["warn" (fn [& a] (write "WARN " a))]
       ["error" (fn [& a] (write "ERROR " a))]
       ["trace" (fn [& a] (write "TRACE " a))]
       ["table" (fn [& a] (write "" a))]
       ["dir" (fn [& a] (write "" a))]
       ["assert" (fn [& a] (when (not (j/js-truthy? (first a))) (write "Assertion failed: " (rest a))))]
       ["group" (fn [& a] (write "" a) (swap! -depth inc) nil)]
       ["groupCollapsed" (fn [& a] (write "" a) (swap! -depth inc) nil)]
       ["groupEnd" (fn [& _] (swap! -depth (fn [d] (max 0 (dec d)))) nil)]
       ["time" (fn [& _] nil)]
       ["timeEnd" (fn [& _] nil)]])))
