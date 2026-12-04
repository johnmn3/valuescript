(ns future-cancel
  "L13 C4 (mesh): cancel a future that has not started. With two workers the first two futures occupy them for
   600 ms; the third waits behind the first on its worker. Cancelling it answers true, `future-cancelled?` is true,
   and `@f` throws CancellationException. Expected: cancel= [true true :cancelled]. Run with --workers 2."
  (:require [vs.thread]))
(let [a (future (Thread/sleep 600) :a)
      b (future (Thread/sleep 600) :b)
      c (future :late)]
  (Thread/sleep 100)
  (let [cancelled (future-cancel c)
        flag (future-cancelled? c)
        r (try @c :no-throw (catch java.util.concurrent.CancellationException e :cancelled))]
    (println "cancel=" (pr-str [cancelled flag r]))))
