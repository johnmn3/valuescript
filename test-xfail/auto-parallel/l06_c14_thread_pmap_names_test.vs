;; gaps: APF-6 · constraints: C14
;;
;; C14: thread-pmap, thread-pmap-sync (2- and 3-arity) resolve as core names from user code and are the one engine
;; vs.thread's thread-pmap, thread-pmap-sync and thread-pmap-chunked delegate to — one engine, no second serial body
;; (VSv1 1b37d45e:src/vs/runtime.js:5818-5843: 'thread-pmap' → thread.pmap, the one engine; pmap_ → (thread-pmap f
;; coll), macros.js:1120-1128). thread.vs's own serial reduce/conj bodies were a second, weaker implementation that a
;; (:require [vs.thread :refer [thread-pmap]]) shadowed the core name with. thread-join / thread-worker-loop /
;; thread-worker? and the page-sync stubs are L05's rows.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): the core names answer (R2c:
;; (thread-pmap inc [1 2 3]) → (2 3 4)), but vs.thread's bodies are serial reduce/conj, so the counters differ under
;; any dispatch, and the counters' rows do not exist (the file does not compile). Green on a builder carrying L06's
;; core.vs + thread.vs; then moves to vs/test/vs/auto-parallel/.
(ns l06-c14-thread-pmap-names-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread :as th]
            [l06-par-stats :refer [l06-par-stats l06-par-reset!]]))

(deftest l06-c14-core-names-resolve-and-answer
  (is (= [2 3 4] (vec (thread-pmap inc [1 2 3]))))
  (is (= [3 3] (thread-pmap-sync (fn [c] (reduce + c)) [[1 2] [3]])))
  (is (= [3 3] (thread-pmap-sync (fn [c] (reduce + c)) [[1 2] [3]] +)))
  (is (= (vec (range 1 3001)) (vec (thread-pmap inc (range 3000))))))

(deftest l06-c14-vs-thread-delegates-to-the-engine
  (let [via-module (do (l06-par-reset!) (th/thread-pmap-sync inc (vec (range 4096))) (l06-par-stats))
        via-core (do (l06-par-reset!) (thread-pmap-sync inc (vec (range 4096))) (l06-par-stats))]
    (is (= via-module via-core))
    (is (<= 2 (first via-core))))
  (is (= (th/thread-pmap-chunked inc (range 3000) 1024) (vec (thread-pmap inc (range 3000)))))
  (is (= (th/thread-pmap inc (range 3000)) (vec (thread-pmap inc (range 3000))))))
