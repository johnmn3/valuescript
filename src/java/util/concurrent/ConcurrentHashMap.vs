(ns java.util.concurrent.ConcurrentHashMap
  "java.util.concurrent.ConcurrentHashMap — the JDK surface (UP1 A6c; A6-CONTRACT.md §4; clinj's atom-backed map):
   java.util.AbstractMap's Map over an atom (one thread: every compound operation — putIfAbsent, computeIfAbsent,
   merge — is atomic by construction), refusing a nil key or value with NullPointerException as the JDK's does." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractMap :as am]))

(defn -nn [x] (when (nil? x) (i/throw! "java.lang.NullPointerException" nil)) x)

(defn -m [mname] (get am/-methods mname))

(i/register-class! "java.util.concurrent.ConcurrentHashMap"
  {:super "java.util.AbstractMap"
   :interfaces ["java.util.concurrent.ConcurrentMap" "java.util.Map" "java.io.Serializable"]
   :ctor (fn
           ([] (am/-new "java.util.concurrent.ConcurrentHashMap" false nil))
           ([x] (if (number? x)
                  (if (< x 0)
                    (i/throw! "java.lang.IllegalArgumentException" nil)
                    (am/-new "java.util.concurrent.ConcurrentHashMap" false nil))
                  (let [m (am/-new "java.util.concurrent.ConcurrentHashMap" false nil)]
                    (doseq [e (or (am/-as-entries x) (i/throw! "java.lang.NullPointerException" nil))]
                      ((-m "put") m (-nn (first e)) (-nn (second e))))
                    m)))
           ([capacity load] (am/-new "java.util.concurrent.ConcurrentHashMap" false nil))
           ([capacity load level] (am/-new "java.util.concurrent.ConcurrentHashMap" false nil)))
   :methods
   {"get"             (fn [this k] ((-m "get") this (-nn k)))
    "getOrDefault"    (fn [this k d] ((-m "getOrDefault") this (-nn k) d))
    "containsKey"     (fn [this k] ((-m "containsKey") this (-nn k)))
    "containsValue"   (fn [this v] ((-m "containsValue") this (-nn v)))
    "contains"        (fn [this v] ((-m "containsValue") this (-nn v)))
    "put"             (fn [this k v] ((-m "put") this (-nn k) (-nn v)))
    "putIfAbsent"     (fn [this k v] ((-m "putIfAbsent") this (-nn k) (-nn v)))
    "remove"          (fn ([this k] ((-m "remove") this (-nn k))) ([this k v] (if (nil? v) false ((-m "remove") this (-nn k) v))))
    "replace"         (fn ([this k v] ((-m "replace") this (-nn k) (-nn v)))
                          ([this k ov nv] ((-m "replace") this (-nn k) (-nn ov) (-nn nv))))
    "computeIfAbsent" (fn [this k f] ((-m "computeIfAbsent") this (-nn k) (-nn f)))
    "computeIfPresent" (fn [this k f] ((-m "computeIfPresent") this (-nn k) (-nn f)))
    "compute"         (fn [this k f] ((-m "compute") this (-nn k) (-nn f)))
    "merge"           (fn [this k v f] ((-m "merge") this (-nn k) (-nn v) (-nn f)))
    "mappingCount"    (fn [this] ((-m "size") this))}})
