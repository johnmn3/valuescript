(ns l09-cc-auto-03
  "L09 CC-AUTO-03 (mesh leg of test/core-census/cc_auto_03_test.vs): `auto-par>>` dispatches parallel-safe groups over workers.
   The value equals the sequential computation, and the group's map bodies ran on worker threads: the sum of per-element
   `thread-worker?` flags over (range 10000) is positive (a worker ran a chunk; VSv1 macros.js:1603 sends parallel-safe groups
   through pmap). The hostless half (value + every element visited) stays in the test file. Prints `cc-auto-03: PASS` or
   `cc-auto-03: FAIL <labels> workers-ran=<n>`. Run with --workers 2. The top level runs on main only. The row reads XFAIL
   until L06's engine places `auto-par>>` chunks on workers (run.py row note)."
  (:require [vs.thread :as th]))
(when (zero? (th/worker-id))
  (let [bad (atom [])
        chk (fn [label ok] (when-not ok (reset! bad (conj @bad label))))
        expected (reduce + (sequence (comp (map inc) (filter odd?)) (range 10000)))]
    (chk "value" (= expected (auto-par>> (range 10000) (map inc) (filter odd?) (reduce +))))
    (let [ran (auto-par>> (range 10000) (map (fn [x] (if (th/thread-worker?) 1 0))) (reduce +))]
      (chk "ran-on-workers" (pos? ran))
      (println "cc-auto-03: workers-ran=" ran))
    (println "cc-auto-03:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))
