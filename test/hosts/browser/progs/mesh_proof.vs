(ns browser-mesh-proof
  "P2 (browser mesh host) proof program (atom.broker c211094827f:vs/term/test/browser_mesh_proof.vs) — the same file runs under the Node mesh host (the reference
   result) and under the browser mesh host in headless Chromium (the result under test).

   Shape: main posts three futures. A and B each sleep 3000 ms and then answer a vector holding a
   string and a keyword (the worker-literal shape: a worker whose literal globals were never
   initialized answers nil for these). C answers at once with a string, a keyword, and a persistent
   vector it builds itself, on the worker, from (range 100).

   A correct mesh run shows: C joined while A and B are still asleep (c-elapsed well under 3000),
   the whole run finishing in little more than one sleep (total well under the 6000 serial sum —
   so A and B ran on different workers, each blocked independently), three distinct nonzero worker
   ids, and every string/keyword intact. Main reduces C's worker-built vector: a corrupted return
   throws here instead of printing."
  (:require [vs.thread :refer [thread-future thread-join worker-id]]))

(let [t0 (System/currentTimeMillis)
      fa (thread-future (fn [] (Thread/sleep 3000) [:a (worker-id) "alpha" :kw-a]))
      fb (thread-future (fn [] (Thread/sleep 3000) [:b (worker-id) "beta" :kw-b]))
      fc (thread-future (fn [] [:c (worker-id) "gamma" :kw-c (into [] (range 100))]))
      rc (thread-join fc)
      t1 (System/currentTimeMillis)
      ra (thread-join fa)
      rb (thread-join fb)
      t2 (System/currentTimeMillis)]
  (println "proof-main-worker=" (worker-id))
  (println "proof-c=" rc)
  (println "proof-c-vecsum=" (reduce + (nth rc 4)))
  (println "proof-c-elapsed-ms=" (- t1 t0))
  (println "proof-a=" ra)
  (println "proof-b=" rb)
  (println "proof-total-elapsed-ms=" (- t2 t0)))
