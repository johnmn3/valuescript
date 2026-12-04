(ns g1-y4-vswap-contention-direct
  "G1 Y4 (volatile), D1-2 item 1 + item 8: a volatile is an ephemeral atom in the runtime atom domain, and its only write
   is a swap / reset on that atom, on any thread. W workers, spawned and joined DIRECTLY (f0 / f1 let-bound, each joined
   by name: g1_y1_var_contention_direct.vs's shape, D1-18), each run 2,000 rounds of `vswap!` on four shared volatiles —
   one per entry the language has: (vswap! v f) · (vswap! v f x) · (vswap! v f x y) · (vswap! v f x y z p), the last
   through the variadic defn — and one `swap!` of an atom, the control. Every volatile must end at W x 2,000, as the
   atom does: a lost update is a vswap! that read, applied f, and wrote over another worker's write (a read-apply-blind-
   write, not a swap). Replay-safe as Y1's: defonce'd state, the joins checked before the print."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defonce v2 (volatile! 0))
(defonce v3 (volatile! 0))
(defonce v4 (volatile! 0))
(defonce vn (volatile! 0))
(defonce a (atom 0))
(defn rounds []
  (dotimes [k 2000]
    (vswap! v2 inc)
    (vswap! v3 + 1)
    (vswap! v4 + 1 0)
    (vswap! vn + 1 0 0 0)
    (swap! a inc))
  :done)
(let [w 2
      f0 (thread-future (fn [] (rounds)))
      f1 (thread-future (fn [] (rounds)))
      j0 (thread-join f0)
      j1 (thread-join f1)]
  (when (= [j0 j1] [:done :done])
    (println "v2=" @v2 "v3=" @v3 "v4=" @v4 "vn=" @vn "atom=" @a "expected=" (* w 2000))))
