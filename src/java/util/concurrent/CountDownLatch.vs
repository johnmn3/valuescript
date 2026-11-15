(ns java.util.concurrent.CountDownLatch
  "java.util.concurrent.CountDownLatch — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). The count lives in an atom
   inside {:vs-type \"java.util.concurrent.CountDownLatch\" :count <atom>}. With the synchronous executors a task has
   counted down before the caller awaits, so await returns at once at zero; await on a count no other thread can
   lower would block forever on the JDK — here it is an IllegalStateException naming why (the timed await answers
   false, as a wait that ran out does)." {:vs/lang true}
  (:require [vs.interop :as i]))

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
                  ([this]
                   (when (> (deref (get this :count)) 0)
                     (i/throw! "java.lang.IllegalStateException"
                               (str "CountDownLatch.await: the count is " (deref (get this :count))
                                    " and no other thread can count it down (single-threaded ValueScript)")))
                   nil)
                  ([this timeout unit] (= 0 (deref (get this :count)))))
    "toString"  (fn [this] (str "java.util.concurrent.CountDownLatch[Count = " (deref (get this :count)) "]"))}})
