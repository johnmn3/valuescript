(ns java.util.Optional
  "java.util.Optional — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). An Optional is the immutable value
   {:vs-type \"java.util.Optional\" :present <bool> :value <v>}: equal by value, as Optional.equals compares the
   values. The functional arguments are ValueScript fns (Clojure 1.12 passes a fn for a functional interface) or
   shims answering the interface's method (apply, test, get, accept, run).

   Optional/empty carries a core name (empty). It is reached by its qualified name only (java.util.Optional/empty):
   the link binds a bare core name to the core fn, never to a library's defn (boot.wat $lk_nameeq, 50e4a5db)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]
            [java.util.NoSuchElementException]))

(def -none (i/new-object "java.util.Optional" {:present false :value nil}))

(defn -some [v] (i/new-object "java.util.Optional" {:present true :value v}))

(defn empty
  "Optional/empty"
  []
  -none)

(defn of
  "Optional/of: NullPointerException for nil"
  [v]
  (if (nil? v) (i/throw! "java.lang.NullPointerException" nil) (-some v)))

(defn ofNullable [v] (if (nil? v) -none (-some v)))

(defn -call0 [f sam] (if (fn? f) (f) (i/invoke f sam)))

(defn -present? [this] (true? (get this :present)))

(i/register-class! "java.util.Optional"
  {:super "java.lang.Object"
   :interfaces []
   :methods
   {"isPresent"   (fn [this] (-present? this))
    "isEmpty"     (fn [this] (not (-present? this)))
    "get"         (fn [this] (if (-present? this) (get this :value) (i/throw! "java.util.NoSuchElementException" "No value present")))
    "orElseThrow" (fn
                    ([this] (if (-present? this) (get this :value) (i/throw! "java.util.NoSuchElementException" "No value present")))
                    ([this supplier] (if (-present? this) (get this :value) (throw (-call0 supplier "get")))))
    "orElse"      (fn [this other] (if (-present? this) (get this :value) other))
    "orElseGet"   (fn [this supplier] (if (-present? this) (get this :value) (-call0 supplier "get")))
    "ifPresent"   (fn [this f] (when (-present? this) (ac/-fn1 f (get this :value) "accept")) nil)
    "ifPresentOrElse" (fn [this f g] (if (-present? this) (ac/-fn1 f (get this :value) "accept") (-call0 g "run")) nil)
    "map"         (fn [this f] (if (-present? this) (ofNullable (ac/-fn1 f (get this :value) "apply")) -none))
    "flatMap"     (fn [this f]
                    (if (-present? this)
                      (let [r (ac/-fn1 f (get this :value) "apply")]
                        (if (nil? r) (i/throw! "java.lang.NullPointerException" nil) r))
                      -none))
    "filter"      (fn [this p] (if (and (-present? this) (true? (boolean (ac/-fn1 p (get this :value) "test")))) this -none))
    "or"          (fn [this supplier] (if (-present? this) this (-call0 supplier "get")))
    "equals"      (fn [this o] (= this o))
    "hashCode"    (fn [this] (ac/-java-hash (get this :value)))
    "toString"    (fn [this] (if (-present? this) (str "Optional[" (ac/-java-str (get this :value)) "]") "Optional.empty"))}})
