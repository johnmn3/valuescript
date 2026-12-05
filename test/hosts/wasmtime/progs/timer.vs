(ns timer-prog
  "L18 C2 program: the host's timer family. Waits 300 ms through vs.host/timer-wait (the host's wait; the program is
   suspended meanwhile), prints whether at least 250 ms passed, then waits two timers at once and prints their order."
  (:require [vs.host :as host]))

(let [t0 (System/currentTimeMillis)]
  (host/timer-wait 300)
  (println (str "waited:" (>= (- (System/currentTimeMillis) t0) 250))))

;; two timers in flight together: the shorter answers first
(let [slow (host/request! [:timer :wait 400])
      fast (host/request! [:timer :wait 100])
      first-in (first (host/await-any! [slow fast]))]
  (println (str "first:" (if (= first-in fast) "fast" "slow"))))

;; H4: the host's `random bytes` (os.urandom): two draws of 16 bytes as hex
(println (str "random:" (host/random-hex 16) " " (host/random-hex 16)))
