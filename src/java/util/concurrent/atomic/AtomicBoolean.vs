(ns java.util.concurrent.atomic.AtomicBoolean
  "java.util.concurrent.atomic.AtomicBoolean — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): the value in an atom
   inside {:vs-type \"java.util.concurrent.atomic.AtomicBoolean\" :value <atom>}." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -cas [this e u]
  (let [a (get this :value)]
    (if (= (deref a) (boolean e)) (do (reset! a (boolean u)) true) false)))

(i/register-class! "java.util.concurrent.atomic.AtomicBoolean"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable"]
   :ctor (fn ([] (i/new-object "java.util.concurrent.atomic.AtomicBoolean" {:value (atom false)}))
             ([v] (i/new-object "java.util.concurrent.atomic.AtomicBoolean" {:value (atom (boolean v))})))
   :methods
   {"get"               (fn [this] (deref (get this :value)))
    "getPlain"          (fn [this] (deref (get this :value)))
    "getOpaque"         (fn [this] (deref (get this :value)))
    "getAcquire"        (fn [this] (deref (get this :value)))
    "set"               (fn [this v] (reset! (get this :value) (boolean v)) nil)
    "lazySet"           (fn [this v] (reset! (get this :value) (boolean v)) nil)
    "setPlain"          (fn [this v] (reset! (get this :value) (boolean v)) nil)
    "setOpaque"         (fn [this v] (reset! (get this :value) (boolean v)) nil)
    "setRelease"        (fn [this v] (reset! (get this :value) (boolean v)) nil)
    "getAndSet"         (fn [this v] (let [old (deref (get this :value))] (reset! (get this :value) (boolean v)) old))
    "compareAndSet"     (fn [this e u] (-cas this e u))
    "weakCompareAndSet" (fn [this e u] (-cas this e u))
    "weakCompareAndSetPlain" (fn [this e u] (-cas this e u))
    "weakCompareAndSetVolatile" (fn [this e u] (-cas this e u))
    "compareAndExchange" (fn [this e u] (let [w (deref (get this :value))] (-cas this e u) w))
    "toString"          (fn [this] (str (deref (get this :value))))}})
