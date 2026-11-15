(ns l09-cc-stream-05
  "L09 CC-STREAM-05 (mesh leg of test/core-census/cc_stream_05_test.vs; its no-reader and closed halves stay hostless):
   `offer!` never parks. No reader parked -> false at once; a worker parked in <!! -> true and the reader receives the
   value; a closed stream -> false at once. Each call under a 1 s watchdog. Prints `cc-stream-05: PASS` or
   `cc-stream-05: FAIL <labels>`. Run with --workers 2."
  (:require [vs.thread :refer [worker-id]]))

(defn watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(when (zero? (worker-id))
  (let [bad (atom [])
        chk (fn [label ok] (when-not ok (reset! bad (conj @bad label))))]
    (let [s (stream)
          v (watch 1000 (fn [] (offer! s 1)))]
      (chk "no-reader-did-not-park" (not= ::tripped v))
      (chk "no-reader-false" (= false v)))
    (let [s (stream)
          rf (future (<!! s))]
      (Thread/sleep 50)
      (let [v (watch 1000 (fn [] (offer! s 2)))]
        (chk "parked-did-not-park" (not= ::tripped v))
        (chk "parked-true" (= true v)))
      (let [v (watch 5000 (fn [] @rf))]
        (chk "reader-woke" (not= ::tripped v))
        (chk "reader-got-2" (= 2 v))))
    (let [s (stream)]
      (close! s)
      (let [v (watch 1000 (fn [] (offer! s 3)))]
        (chk "closed-did-not-park" (not= ::tripped v))
        (chk "closed-false" (= false v))))
    (println "cc-stream-05:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))
