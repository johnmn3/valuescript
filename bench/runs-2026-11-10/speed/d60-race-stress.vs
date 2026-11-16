(ns d56-race
  "D56 and its class: unpinned atom reads (rt-atom-peek outside the write pin) racing writers on other threads.
   Modes (the first non-\"--\" arg): note -- vs.core/prog-h-type-note! from 4 thread-futures (a swap! on the global
   struct-type registry, through prog-h-state-swap-loop!'s opening peek); memo -- one memoized fn called from 4
   thread-futures with distinct args (prog-h-memo-call's two unpinned peeks of the cache + its plain write); swapc -- a
   closure swap! on a user atom from 4 thread-futures. Every iteration also makes short-lived strings, so the flush runs."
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
