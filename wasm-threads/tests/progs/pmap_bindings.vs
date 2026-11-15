(ns pmap-bindings
  "L05 round 3 MF3: the auto-parallel engine conveys bindings. Clojure's pmap runs each element through `future`, and a
   future runs its body under binding-conveyor-fn -- the bindings in force where it was made. In VSv2 bindings are per
   thread (kernel bnd.vs), so the engine's spawns (core.vs prog-h-par-dispatch, prog-h-lzpmap, prog--thread-pmap--2)
   carry the frame captured at the spawn (prog-h-convey) to the worker; a bare thunk read the var's ROOT there. Each
   line prints the distinct [value on-a-worker?] pairs the body saw, so a line that ran on main cannot pass. Expected:
   `pmap= [[2 true]]` (pmap, one 1024-chunk), `pmap-chunks= [[3 true]]` (pmap over three chunks, each spawned lazily
   inside the binding), `pmap-sync= [[4 true]]` (pmap-sync: thread-pmap-chunks / prog-h-par-dispatch, three chunks),
   `root= 1` (main's root untouched). Under per-thread binding WITHOUT conveyance each reads [[1 true]]."
  (:require [vs.thread :refer [thread-worker?]]))
(def ^:dynamic *x* 1)
(defn seen [_] [*x* (thread-worker?)])
(println "pmap=" (binding [*x* 2] (vec (distinct (pmap seen (range 3))))))
(println "pmap-chunks=" (binding [*x* 3] (vec (distinct (pmap seen (range 3000))))))
(println "pmap-sync=" (binding [*x* 4] (vec (distinct (pmap-sync seen (range 3000))))))
(println "root=" *x*)
