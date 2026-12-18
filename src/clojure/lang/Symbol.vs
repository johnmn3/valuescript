(ns clojure.lang.Symbol
  "clojure.lang.Symbol — the statics and instance methods of a symbol (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md): Symbol/intern and Symbol/create split \"ns/name\" at the FIRST slash
   (\"/\" alone is a name), as clojure.core/symbol does; getName, getNamespace, toString, compareTo, invoke,
   meta / withMeta. hashCode / hasheq are clojure.lang.Util's." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn split-name
  "[ns name] of \"ns/name\": split at the first '/' unless the string is \"/\" (no namespace then)"
  [s]
  (let [k (clojure.string/index-of s "/")]
    (if (or (nil? k) (= s "/") (= k 0)) [nil s] [(subs s 0 k) (subs s (+ k 1))])))

(defn intern
  "Symbol.intern(nsname) / (ns, name)"
  ([nsname] (let [[ns nm] (split-name nsname)] (symbol ns nm)))
  ([ns nm] (symbol ns nm)))

(defn create
  "Symbol.create(nsname) / (ns, name)"
  ([nsname] (let [[ns nm] (split-name nsname)] (symbol ns nm)))
  ([ns nm] (symbol ns nm)))

(defn compare-symbols
  "Symbol.compareTo: nil namespace first, then the namespaces, then the names (String.compareTo's sign)"
  [a b]
  (let [na (namespace a) nb (namespace b)]
    (cond (= a b) 0
          (and (nil? na) (some? nb)) -1
          (and (some? na) (nil? nb)) 1
          (and (some? na) (not= na nb)) (clojure.core/compare na nb)
          :else (clojure.core/compare (name a) (name b)))))

(i/register-class! "clojure.lang.Symbol"
  {:super "clojure.lang.AFn"
   :interfaces ["clojure.lang.IObj" "java.lang.Comparable" "clojure.lang.Named" "java.io.Serializable" "clojure.lang.IHashEq"]
   :methods {"getName"      (fn [this] (name this))
             "getNamespace" (fn [this] (namespace this))
             "toString"     (fn [this] (str this))
             "compareTo"    (fn [this o] (compare-symbols this o))
             "invoke"       (fn ([this m] (get m this)) ([this m nf] (get m this nf)))
             "meta"         (fn [this] (meta this))
             "withMeta"     (fn [this m] (with-meta this m))
             "equals"       (fn [this o] (= this o))}})
