(ns java.util.concurrent.CountDownLatch
  "java.util.concurrent.CountDownLatch — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). The count lives in an atom
   inside {:vs-type \"java.util.concurrent.CountDownLatch\" :count <atom>}, shared by every worker. Multi-threaded,
   as every `vs` run is (2026-11-27; before, await on a count above zero threw \"no other thread can count it down\"):
   await blocks until other threads count it to zero (the timed await answers false when the time ran out first)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.concurrent.FutureTask :as ft]))

(i/register-class! "java.util.concurrent.CountDownLatch"
  {:super "java.lang.Object"
   :interfaces []
   :ctor (fn [n]
           (when (< n 0) (i/throw! "java.lang.IllegalArgumentException" "count < 0"))
           (i/new-object "java.util.concurrent.CountDownLatch" {:count (atom n)}))
   :methods
   {"countDown" (fn [this] (swap! (get this :count) (fn [c] (if (> c 0) (- c 1) 0))) nil)
    "getCount"  (fn [this] (deref (get this :count)))
    "await"     (fn
                  ([this] (ft/-wait-until (fn [] (= 0 (deref (get this :count)))) nil) nil)
                  ([this timeout unit] (ft/-wait-until (fn [] (= 0 (deref (get this :count)))) (ft/-ms timeout unit))))
    "toString"  (fn [this] (str "java.util.concurrent.CountDownLatch[Count = " (deref (get this :count)) "]"))}})
