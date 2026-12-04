(ns bindings
  "L05 C7 (T6): dynamic bindings are per thread, and a future conveys the bindings in force at its creation (Clojure:
   `binding` binds for the current thread only; `future` runs its body under binding-conveyor-fn, the frame captured
   when it was made; VSv1 runtime.js _conveyedBindings :5733-5760). The futures are joined with vs.thread/thread-join
   (it joins a core future through vs.thread's own hooks, so this program needs no builder-side deref). Expected:
   `conv= 2` (a future made inside (binding [*x* 2]) reads 2 on its worker); `own= [3 4]` (two futures on two workers,
   each binding *x* around a sleep, each reads its own value); `iso= 1` (a worker that binds nothing reads the root
   while another worker's binding is in force); `root= 1` (main's root is untouched).
   Under a SHALLOW binding -- a push that sets the var's value in the slab's one var table -- conv passes by accident
   (main is still inside its binding) and own / iso read another thread's value."
  (:require [vs.thread :refer [thread-join]]))
(def ^:dynamic *x* 1)
(println "conv=" (binding [*x* 2] (thread-join (future *x*))))
(println "own=" (let [a (future (binding [*x* 3] (Thread/sleep 150) *x*))
                      b (future (binding [*x* 4] (Thread/sleep 150) *x*))]
                  [(thread-join a) (thread-join b)]))
(println "iso=" (let [a (future (binding [*x* 5] (Thread/sleep 300) *x*))
                      b (future (Thread/sleep 100) *x*)]
                  (thread-join a)
                  (thread-join b)))
(println "root=" *x*)
