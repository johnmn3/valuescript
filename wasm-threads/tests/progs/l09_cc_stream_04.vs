(ns l09-cc-stream-04
  "L09 CC-STREAM-04 (mesh leg of test/core-census/cc_stream_04_test.vs, whose assertions are all two-thread: it lives in
   test-xfail/core-census): `>!!` / `<!!` rendezvous handoff. A worker parks in (<!! s) while main does (>!! s 42) and
   the reader gets 42; the reverse order (a worker parks in >!! first, main takes) delivers :ping and >!! answers nil; 100
   sequential handoffs lose no wakeup. Prints `cc-stream-04: PASS` or `cc-stream-04: FAIL <labels>`. Run with
   --workers 3."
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
          rf (future (<!! s))]
      (Thread/sleep 50)
      (chk "reader-first-put-nil" (nil? (>!! s 42)))
      (let [v (watch 5000 (fn [] @rf))]
        (chk "reader-woke" (not= ::tripped v))
        (chk "reader-got-42" (= 42 v))))
    (let [s (stream)
          wf (future (>!! s :ping))]
      (Thread/sleep 50)
      (chk "writer-first-take" (= :ping (<!! s)))
      (let [v (watch 5000 (fn [] @wf))]
        (chk "writer-released" (not= ::tripped v))
        (chk "writer-put-nil" (nil? v))))
    (chk "100-handoffs"
         (every? true?
                 (doall (for [i (range 100)]
                          (let [s (stream)
                                rf (future (<!! s))]
                            (>!! s i)
                            (= i (watch 5000 (fn [] @rf))))))))
    (println "cc-stream-04:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))
