(ns l06-available-processors
  "L06 C7 / C16 (mesh leg): (available-processors) answers the
   threads that will run work -- 1 under plain wasmtime, the host's --workers N under the mesh (the thread transform
   rewires vs.core/prog--available-processors--0 to the TCB's worker count); @(thread-warm-pool!) is that count (a
   realized delay). Prints `l06-c7 procs=<n>` and `l06-c16 pool=<n>`; the harness reads the LAST line of each (main's).
   The pmap-sync probe gives the thread transform a spawn site to rewire (its `par-hooks` need), as every mesh prog
   that reaches the engine has.")

(println (str "l06-c7 probe=" (reduce + (pmap-sync inc (range 2048)))))
(println (str "l06-c7 procs=" (available-processors)))
(println (str "l06-c16 pool=" @(thread-warm-pool!)))
(println (str "l06-c16 realized=" (realized? (thread-warm-pool!))))
