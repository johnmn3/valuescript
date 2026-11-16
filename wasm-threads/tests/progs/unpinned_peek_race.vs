(ns unpinned-peek-race
  "D56 and its class (2026-11-10): a runtime read of an atom another thread writes takes a pin before it reads. An
   unpinned rt-atom-peek reads the version with no pin (katom_now) and then keeps it in the scope (tally_handout), so a
   writer on another thread can drop and flush that version between the read and the keep; the scope then holds a
   freed block and drops it again at its close (the tally counts a refused hold: unheld). Four thread-futures per mode:
   memo -- one memoized fn called with distinct args (prog-h-memo-call reads its cache, then writes it); note --
   vs.core/prog-h-type-note! (a swap! on the global struct-type registry through prog-h-state-swap-loop!, whose operand
   check peeked the registry with no pin); swapc -- a closure swap! on a user atom. Every iteration also makes
   short-lived strings so the flush runs. MEASURED on pair 756da5f9 at 3000 per worker: memo unheld=1 in 2 of 3 runs,
   note and swapc 0 of 3; vanilla 1BRC 5M rows / 4 workers (the swap-loop site, through prog-h-type-note!) unheld=1 in
   3 of 10. The row reads `RESULT <mode> ok= true` and the tally's unheld=0 (VS_MESH_TALLY_STATS=1)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def args (filter #(not= "--" %) *command-line-args*))
(def mode (first args))
(def n (if (second args) (parse-long (second args)) 3000))
(def mf (memoize (fn [x] (str "v" x))))
(def ua (atom {}))
(defn churn [w i] (count (str "x" i "-" w "-" (str i i))))
(defn work [w]
  (loop [i 0 c 0]
    (if (< i n)
      (let [id (+ (* w 1000000) i)]
        (cond
          (= mode "note") (vs.core/prog-h-type-note! id (str "q" id) ["a" "b"])
          (= mode "memo") (mf id)
          (= mode "swapc") (swap! ua (fn [m] (assoc m (str "k" w "-" (mod i 40)) [i w]))))
        (recur (+ i 1) (+ c (churn w i))))
      c)))
;; the registry exists before the workers start (type-note! creates it with a plain var set, not a CAS)
(when (= mode "note") (vs.core/prog-h-type-note! -1 "q-init" ["a"]))
(let [fs (mapv (fn [w] (thread-future (fn [] (work w)))) (range 4))
      cs (mapv thread-join fs)
      ok (cond
           (= mode "note") (let [m @(vs.core/rt-var-find " vs-struct-types")]
                             (every? (fn [w] (every? (fn [i] (contains? m (+ (* w 1000000) i))) (range n))) (range 4)))
           (= mode "memo") (every? (fn [w] (every? (fn [i] (= (mf (+ (* w 1000000) i)) (str "v" (+ (* w 1000000) i)))) (range n))) (range 4))
           (= mode "swapc") (= 160 (count @ua))
           :else false)]
  (println "RESULT" mode "ok=" ok "churn=" (reduce + 0 cs)))
