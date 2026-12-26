;; vs-test-timeout: 300
;; lazy_throw_restore_race_test.vs — b1 PLANS.md Unit 1 validation, "the throw-restore race: a stale racer must fail, and
;; neither state may leak" (Area 1 Option A; written 2026-11-05, not run).
;;
;; The protocol (core.vs lazy-force / lazy-run / lazy-cas!): a claim swaps the pending state [0 f] (block S1) for [1 tid f];
;; a thunk that throws puts a FRESH pending state [0 f] (block S3) back. A racer that peeked S1 before the claim and CASes
;; only now is STALE. Today atom_cas compares the digest band (atom.vs extcid_digest_equal), and S3's content equals S1's,
;; so the stale racer WINS: it displaces S3 and kcas drops S1 — the block it passed, already dropped by the first claim —
;; so S3 keeps the slot's hold (and f through it) for the run (b1 finding 1's shape inside the lazy protocol). Under Option
;; A the state is a frame compared by identity: the stale CAS fails and the racer re-reads. Either way realize-once stands
;; (the stale win is a legitimate second run after a throw), so the observable is memory: neither S1 nor S3 may stay.
;;
;; THREADS. On `vs test` the futures run in turn on one thread: the race does not happen, and the file checks the
;; protocol's answers and that the one-thread throw-restore path leaks nothing. The race runs on the mesh:
;;   vs run --workers 2 vs/test/vs/lazy_throw_restore_race_test.vs
;; (g1_y5_lazy_contention_direct.vs's shape: both workers force the same K carriers in order, lined up by a start gate).
(ns lazy-throw-restore-race-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]
            [vs.thread :refer [thread-future thread-join mesh-active?]]))

(defn- live [] (reduce + (:live (m/classes))))

;; the flush is batched (docs/maintenance.md, 2026-11-13) and parks what a freed block held for the flush after it, so a
;; settle is one round a level of the tree let go. MEASURED (2026-12-25, pair 7e9b17a4afec7c58): four epochs and then three
;; sweeps left 17,389 blocks of the race waiting, 0 of them under VS_TALLY_FLUSH=strict; forty rounds leave 4
(defn- settle! []
  (dotimes [_ 40] (vs.core/rt-epoch-inc) (vs.core/rt-sweep)))

;; a carrier whose thunk throws on its FIRST run and answers (list i) on every later one; `runs` counts every run
(defn- throw-once [runs i]
  (let [mine (atom 0)]
    (lazy-seq (swap! runs inc)
              (if (= 1 (swap! mine inc)) (throw (ex-info "first run fails" {:i i})) (list i)))))

;; force s: a throw is caught and s forced again (the next force runs the thunk again)
(defn- force-past-throw [s]
  (try (first s) (catch Exception _ (first s))))

(defn- one-thread [n]
  (let [runs (atom 0)]
    (loop [i 0 acc 0]
      (if (< i n)
        (recur (inc i) (+ acc (force-past-throw (throw-once runs (mod i 1000)))))
        [acc @runs]))))

(deftest a-one-thread-throw-restore
  (testing "a thrown first run leaves the carrier pending; the second force realizes it; the thunk ran twice"
    (let [runs (atom 0)
          s (throw-once runs 5)]
      (is (= :thrown (try (first s) :no (catch Exception _ :thrown))))
      (is (= false (realized? s)))
      (is (= 5 (first s)))
      (is (= true (realized? s)))
      (is (= [5] (vec s)))
      (is (= 2 @runs))))
  (testing "2,000 carriers through throw + restore + realize leave fewer than 2,000 live blocks (each restore makes a fresh
            pending state: neither it nor the one it replaced may stay)"
    (one-thread 50)
    (settle!)
    (let [b (live)
          [acc runs] (one-thread 2000)]
      (settle!)
      (is (= 4000 runs))
      (is (= (* 2 (reduce + (range 1000))) acc))
      (let [g (- (live) b)]
        (is (< g 2000) (str "live blocks grew by " g))))))

;; ── the race: W workers force the same K throw-once carriers in the same order ──────────────────────────────────────────
(def ^:private k 3000)

;; the start gate's spin. ON ONE THREAD NO OTHER THREAD CAN MOVE THE GATE: thread-future there is future-call, the body
;; run now on the caller (vs.base.thread/thread-future), so the first future would spin to the cap — 100,000,000 rounds
;; of one call the interpreter tier never promotes (no on-stack replacement; vs.main.build/program-argv) — before the
;; second future is made. So the cap is the mesh's alone.
(defn- spin [gate w]
  (let [cap (if (mesh-active?) 100000000 0)]
    (loop [s 0] (if (and (< @gate w) (< s cap)) (recur (inc s)) s))))

(defn- force-all [seqs gate w]
  (swap! gate inc)
  (spin gate w)
  (loop [r 0 out []]
    (if (< r k) (recur (inc r) (conj out (force-past-throw (nth seqs r)))) out)))

;; the race in a function of its own: a scope keeps every value handed out in it until it closes (docs/memory-model.md, THE
;; TALLY), so the carriers are given back when this returns, not inside the form that counts blocks. MEASURED (2026-12-25,
;; pair 7e9b17a4afec7c58, one thread): with the same let written in the deftest its 3,000 carriers still stood when the
;; blocks were counted (17,445 more, under VS_TALLY_FLUSH=strict too) and were gone in the next form; called as a function
;; the same work leaves 4 blocks a call
(defn- race [w runs]
  (let [gate (atom 0)
        seqs (vec (map (fn [i] (throw-once runs (mod i 1000))) (range k)))
        f0 (thread-future (fn [] (force-all seqs gate w)))
        f1 (thread-future (fn [] (force-all seqs gate w)))
        j0 (thread-join f0)
        j1 (thread-join f1)
        mine (mapv first seqs)
        expect (mapv (fn [i] (mod i 1000)) (range k))]
    [(= expect j0) (= expect j1) (= expect mine) (every? realized? seqs)]))

(deftest b-two-workers-race-the-restore
  (testing "two workers force the same 3,000 throw-once carriers: every carrier realized to its own value, every reader
            agrees, the thunks ran exactly twice each (one throw, one value), and the carriers, states and thunks leave
            fewer than K live blocks once dropped"
    (settle!)
    (let [b (live)
          runs (atom 0)
          r (race 2 runs)]
      (is (= [true true true true] r))
      (is (= (* 2 k) @runs) (str "the thunks ran " @runs " times for " k " carriers"))
      (settle!)
      (let [g (- (live) b)]
        (is (< g k) (str "live blocks grew by " g " over " k " carriers"))))))
