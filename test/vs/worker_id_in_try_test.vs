;; vs-test-timeout: 240
(ns worker-id-in-try-test
  "D3-44 (2026-10-31): `(vs.thread/worker-id)` read inside a `try` on a worker answers that worker's id. THE INLINER
   (program_runtime.vs $il_walkslot) walked a try's slots, and $sv_walk then lifted the try body into a thunk prepared —
   and inlined — as a root of its own: the body was inlined twice, the second pass into the first's copies, so the
   copy `(vs.thread/worker-id*)` became that leaf's body `0`, the thread transform found no call site to rewire, and
   every worker answered 0 (MEASURED on pair c3b47e11: vs/wasm-threads/tests/progs/g1_y2a_cce_where.vs, `results=
   [[:ok 0 0] [:ok 0 0]]` six runs of six, wasmtime and node; the same read outside the try answered 1 and 2). On one
   thread a thread-future runs at creation, on main: every id is 0 and nothing spins. The pin is the mesh run:
   vs run --workers 2 vs/test/vs/worker_id_in_try_test.vs (measured on the wasmtime and node hosts)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(defn spin-until [gate w]
  (loop [s 0] (if (and (< @gate w) (< s 100000000)) (recur (inc s)) s)))

;; both tasks are inside the gate before either reads its id, so they run on two workers at once
(defn id-in-try [gate w]
  (try
    (swap! gate inc)
    (spin-until gate w)
    (vs.thread/worker-id)
    (catch :default e [:threw e])))

(defn id-bare [gate w]
  (swap! gate inc)
  (spin-until gate w)
  (vs.thread/worker-id))

(defn ids-of [f]
  (let [w (if (vs.thread/mesh-active?) 2 0)
        gate (atom 0)
        futs (mapv (fn [_] (thread-future (fn [] (f gate w)))) (range 2))]
    (mapv thread-join futs)))

(deftest worker-id-inside-a-try
  (testing "two tasks on two workers read two distinct ids inside a try"
    (let [ids (ids-of id-in-try)]
      (if (vs.thread/mesh-active?)
        (is (= #{1 2} (set ids)))
        (is (= [0 0] ids))))))

(deftest worker-id-outside-a-try
  (testing "the same read with no try (the guard: it kept its call site before the fix)"
    (let [ids (ids-of id-bare)]
      (if (vs.thread/mesh-active?)
        (is (= #{1 2} (set ids)))
        (is (= [0 0] ids))))))
