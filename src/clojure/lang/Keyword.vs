(ns clojure.lang.Keyword
  "clojure.lang.Keyword — the statics and instance methods of a keyword (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md): Keyword/intern in every arity (a string split at its first slash, a
   symbol, or ns and name), Keyword/find; sym, getName, getNamespace, toString, compareTo, invoke. hashCode /
   hasheq are clojure.lang.Util's.

   Keyword/find is find-keyword: the keyword when one was ever made — a literal of the program, a read, a (keyword …)
   call — else nil; it mints nothing (UP1 A1, program-runtime.wat $kw_find)." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.Symbol :as sym]))

(defn keyword-of
  "the keyword of a symbol, of \"ns/name\" (split at the first slash), or of ns and name"
  ([x] (if (symbol? x)
         (keyword (namespace x) (name x))
         (let [[ns nm] (sym/split-name x)] (keyword ns nm))))
  ([ns nm] (keyword ns nm)))

(defn intern
  "Keyword.intern(sym | nsname) / (ns, name)"
  ([x] (keyword-of x))
  ([ns nm] (keyword-of ns nm)))

(defn find
  "Keyword.find(sym | nsname) / (ns, name): the keyword when one was ever made, else nil (find-keyword)"
  ([x] (find-keyword x))
  ([ns nm] (find-keyword ns nm)))

(i/register-class! "clojure.lang.Keyword"
  {:super "java.lang.Object"
   :interfaces ["clojure.lang.IFn" "java.lang.Comparable" "clojure.lang.Named" "java.io.Serializable" "clojure.lang.IHashEq"]
   :methods {"sym"          (fn [this] (symbol (namespace this) (name this)))
             "getName"      (fn [this] (name this))
             "getNamespace" (fn [this] (namespace this))
             "toString"     (fn [this] (str this))
             "compareTo"    (fn [this o] (sym/compare-symbols (symbol (namespace this) (name this))
                                                              (symbol (namespace o) (name o))))
             "invoke"       (fn ([this m] (get m this)) ([this m nf] (get m this nf)))
             "equals"       (fn [this o] (= this o))}})
