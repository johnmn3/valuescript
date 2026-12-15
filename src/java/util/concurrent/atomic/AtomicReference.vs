(ns java.util.concurrent.atomic.AtomicReference
  "java.util.concurrent.atomic.AtomicReference — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): the value in an atom
   inside {:vs-type \"java.util.concurrent.atomic.AtomicReference\" :value <atom>}. Named divergence: compareAndSet
   compares by value (=), not by the JDK's identity (==) — a value read back from a ValueScript atom is not
   identical? to the one stored (measured), so identity would refuse the read-then-swap every caller writes; an
   equal-but-distinct expected value therefore also matches here." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -same? [a b] (or (identical? a b) (= a b)))

(defn -cas [this e u]
  (let [a (get this :value)]
    (if (-same? (deref a) e) (do (reset! a u) true) false)))

(defn -apply1 [f x] (if (fn? f) (f x) (i/invoke f "apply" x)))
(defn -apply2 [f x y] (if (fn? f) (f x y) (i/invoke f "apply" x y)))

(defn -upd [this f]
  (let [a (get this :value) old (deref a) new (f old)] (reset! a new) [old new]))

(i/register-class! "java.util.concurrent.atomic.AtomicReference"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable"]
   :ctor (fn ([] (i/new-object "java.util.concurrent.atomic.AtomicReference" {:value (atom nil)}))
             ([v] (i/new-object "java.util.concurrent.atomic.AtomicReference" {:value (atom v)})))
   :methods
   {"get"               (fn [this] (deref (get this :value)))
    "getPlain"          (fn [this] (deref (get this :value)))
    "getOpaque"         (fn [this] (deref (get this :value)))
    "getAcquire"        (fn [this] (deref (get this :value)))
    "set"               (fn [this v] (reset! (get this :value) v) nil)
    "lazySet"           (fn [this v] (reset! (get this :value) v) nil)
    "setPlain"          (fn [this v] (reset! (get this :value) v) nil)
    "setOpaque"         (fn [this v] (reset! (get this :value) v) nil)
    "setRelease"        (fn [this v] (reset! (get this :value) v) nil)
    "getAndSet"         (fn [this v] (first (-upd this (fn [_] v))))
    "compareAndSet"     (fn [this e u] (-cas this e u))
    "weakCompareAndSet" (fn [this e u] (-cas this e u))
    "weakCompareAndSetPlain" (fn [this e u] (-cas this e u))
    "weakCompareAndSetVolatile" (fn [this e u] (-cas this e u))
    "compareAndExchange" (fn [this e u] (let [w (deref (get this :value))] (-cas this e u) w))
    "getAndUpdate"      (fn [this f] (first (-upd this (fn [x] (-apply1 f x)))))
    "updateAndGet"      (fn [this f] (second (-upd this (fn [x] (-apply1 f x)))))
    "getAndAccumulate"  (fn [this y f] (first (-upd this (fn [x] (-apply2 f x y)))))
    "accumulateAndGet"  (fn [this y f] (second (-upd this (fn [x] (-apply2 f x y)))))
    "toString"          (fn [this] (let [v (deref (get this :value))] (if (nil? v) "null" (str v))))}})
