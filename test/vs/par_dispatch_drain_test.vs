;; par_dispatch_drain_test.vs — c-speed U2.1 PD (core.vs prog-h-par-dispatch; vs/bench/runs-2026-11-06/u2/U2.1-CHANGES.md §1c row PD):
;; a batch of futures is JOINED IN FULL before the first exception is rethrown. Before, the join loop threw at the first
;; failed future and left the batch's later futures unjoined — on the worker mesh their slots (vs_thread_join claims one)
;; stayed held for the life of the process, so a throw in unit 0 of 32 stranded 31 slots and the next fold in the same
;; process ran with a smaller mesh. Now each join runs under rt-try0, the first exception is kept, the rest are joined,
;; then it is thrown again; later batches are never started.
;;
;; WHAT THIS FILE CAN SEE. On one thread (this file's leg) prog-h-future-spawn runs the unit inline and the join is the
;; identity, so the drain itself is not observable here: the file pins what must hold on EVERY leg — the first exception
;; of the batch comes out as itself (the lowest unit's, when two units throw), the process is unharmed (a second fold in
;; the same process answers), and it does so from a namespace that requires no vs.thread (the engine's hooks are vs.core's;
;; nothing here names the pool). The drain count (every future joined, 4 of 4, 32 of 32 and the first exception out) was
;; MEASURED in THE SESSION with a counting double of prog-h-future-join (vs/bench/runs-2026-11-06/u2/u2.1/core2/pd.out:
;; before 1 / 2 / 6 joins for the cases below, after 4 / 4 / 32), and on the mesh by the wasm-threads harness.
(ns par-dispatch-drain-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- units [n] (vec (map (fn [i] [i]) (range n))))
(defn- unit-fn [bad] (fn [u] (if (some #{bad} u) (throw (ex-info (str "unit-" (first u)) {:unit (first u)})) (* 2 (first u)))))
(defn- caught [thunk] (try (thunk) (catch :default e (ex-message e))))

(deftest a-throw-in-unit-0-then-a-second-fold
  (testing "four units, the first throws: its exception comes out"
    (is (= "unit-0" (caught (fn [] (thread-pmap-chunks (unit-fn 0) (units 4)))))))
  (testing "a second fold in the same process answers, and the same engine can fold again"
    (is (= [0 2 4 6] (thread-pmap-chunks (unit-fn -1) (units 4))))
    (is (= (vec (map #(* 2 %) (range 70))) (thread-pmap-chunks (unit-fn -1) (units 70))))))

(deftest the-first-exception-is-the-one-rethrown
  (testing "two units throw: the lower unit's exception is the one that comes out"
    (let [f (fn [u] (if (odd? (first u)) (throw (ex-info (str "unit-" (first u)) {})) (first u)))]
      (is (= "unit-1" (caught (fn [] (thread-pmap-chunks f (units 4))))))))
  (testing "a throw in a later batch (unit 40 of 70): out as itself, then the engine folds again"
    (is (= "unit-40" (caught (fn [] (thread-pmap-chunks (unit-fn 40) (units 70))))))
    (is (= [0 2 4] (thread-pmap-chunks (unit-fn -1) (units 3))))))

(deftest pmap-sync-survives-a-throw
  (testing "pmap-sync over a coll that throws in its first element, then over one that does not"
    (is (= "unit-0" (caught (fn [] (vec (pmap-sync (fn [i] (if (= i 0) (throw (ex-info "unit-0" {})) i)) (range 100)))))))
    (is (= (vec (range 100)) (vec (pmap-sync identity (range 100)))))))
