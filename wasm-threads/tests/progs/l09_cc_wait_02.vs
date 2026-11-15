(ns l09-cc-wait-02
  "L09 CC-WAIT-02 (mesh leg of test/core-census/cc_wait_02_test.vs; the file's hostless half spells a pending member as
   a bare (vfuture), this row spells it as the file did before: a future whose body sleeps 30 s on a worker): `poll-any` /
   `poll-all` never block. A settled member is returned as [vf value]; nothing settled -> nil; all settled -> the value
   vector in member order; one pending -> nil. Prints `cc-wait-02: PASS` or `cc-wait-02: FAIL <labels>`. Run with
   --workers 6 (the three 30 s sleepers hold three workers for the rest of the run)."
  (:require [vs.thread :refer [worker-id]]))

(defn watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(defn pending [] (future (Thread/sleep 30000) :still-pending))

(when (zero? (worker-id))
  (let [bad (atom [])
        chk (fn [label ok] (when-not ok (reset! bad (conj @bad label))))]
    (let [p (pending)
          s (future 1)
          _ (deref s 5000 ::tripped)           ; settled before the poll (a worker may not have run it yet)
          v (watch 1000 (fn [] (poll-any (waitable-set [p s]))))]
      (chk "any-did-not-block" (not= ::tripped v))
      (chk "any-pair" (= 2 (count v)))
      (chk "any-value" (= 1 (second v))))
    (let [v (watch 1000 (fn [] (poll-any (waitable-set [(pending)]))))]
      (chk "any-none-did-not-block" (not= ::tripped v))
      (chk "any-none-nil" (nil? v)))
    (let [a (future 1)
          b (future 2)
          _ (do (deref a 5000 ::tripped) (deref b 5000 ::tripped))
          v (watch 1000 (fn [] (poll-all (waitable-set [a b]))))]
      (chk "all-did-not-block" (not= ::tripped v))
      (chk "all-values" (= [1 2] v)))
    (let [s (future 1)
          _ (deref s 5000 ::tripped)
          v (watch 1000 (fn [] (poll-all (waitable-set [s (pending)]))))]
      (chk "all-pending-did-not-block" (not= ::tripped v))
      (chk "all-pending-nil" (nil? v)))
    (println "cc-wait-02:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))
