(ns l09-cc-wait-04
  "L09 CC-WAIT-04 (mesh leg of test/core-census/cc_wait_04_test.vs; the file's value and fast-path halves stay hostless,
   its \"it blocked\" half is here): `wait-all` blocks until every member settles. Three futures sleeping 100/200/300 ms;
   (wait-all ws) answers [1 2 3] after at least 250 ms, inside a 5 s watchdog. Prints `cc-wait-04: PASS` or
   `cc-wait-04: FAIL <labels>`. Run with --workers 4."
  (:require [vs.thread :refer [worker-id]]))

(defn watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(when (zero? (worker-id))
  (let [bad (atom [])
        chk (fn [label ok] (when-not ok (reset! bad (conj @bad label))))]
    (let [f1 (future (Thread/sleep 100) 1)
          f2 (future (Thread/sleep 200) 2)
          f3 (future (Thread/sleep 300) 3)
          ws (waitable-set [f1 f2 f3])
          t0 (System/currentTimeMillis)
          v (watch 5000 (fn [] (wait-all ws)))
          dt (- (System/currentTimeMillis) t0)]
      (chk "returned" (not= ::tripped v))
      (when (not= ::tripped v)
        (chk "values-in-member-order" (= [1 2 3] v))
        (chk "blocked-until-last" (>= dt 250))))
    (println "cc-wait-04:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))
