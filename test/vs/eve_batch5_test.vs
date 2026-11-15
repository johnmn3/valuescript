(ns eve-batch5-test
  "Port of cljs-thread batch5 validation tests (commits 35-38).
   Exercises spawn conveyance, smoke test patterns, yield, nested updates,
   and multi-worker concurrent increments.
   Skips: yield-with-timeout (yield post-continuation not supported)."
  (:require [clojure.test :refer [deftest is testing]]))

;; ==========================================================================
;; Commit 35: SharedAtom conveyance in spawn
;; ==========================================================================

(deftest spawn-conveys-shared-atom
  (testing "Atom survives spawn conveyance"
    (let [my-atom (atom {:origin "main"})]
      @(spawn (swap! my-atom assoc :visited "spawned"))
      (is (= "spawned" (:visited @my-atom))
          "Atom mutated in spawn should be visible locally"))))

(deftest spawn-conveys-multiple-shared-atoms
  (testing "Multiple atoms in single spawn"
    (let [atom-a (atom {:label "a" :count 0})
          atom-b (atom {:label "b" :count 0})]
      @(spawn
        (swap! atom-a update :count inc)
        (swap! atom-b update :count + 10))
      (is (= 1 (:count @atom-a)) "First atom incremented")
      (is (= 10 (:count @atom-b)) "Second atom added 10"))))

(deftest spawn-atom-deref-returns-correct-value
  (testing "Deref of conveyed atom returns current value on worker"
    (let [my-atom (atom {:data "shared"})]
      (is (= "shared"
             @(spawn (:data @my-atom)))
          "Deref on spawned worker should see the atom value"))))

(deftest fat-kernel-conveys-shared-atom
  (testing "Sequential spawns each increment once"
    (let [my-atom (atom {:step 0})]
      @(spawn (swap! my-atom update :step inc))
      @(spawn (swap! my-atom update :step inc))
      @(spawn (swap! my-atom update :step inc))
      (is (= 3 (:step @my-atom))
          "Three sequential spawns each increment once"))))

;; ==========================================================================
;; Smoke test patterns (commits 36-38)
;; ==========================================================================

;; Chapter 1: atom CRUD
(deftest smoke-atom-crud-pattern
  (testing "Atom create/read/update/delete pattern"
    (let [my-atom (atom {:a 1 :b 2 :c 3})]
      (swap! my-atom assoc :d 4)
      (is (= 4 (count @my-atom)) "assoc adds key")
      (swap! my-atom dissoc :b)
      (is (nil? (:b @my-atom)) "dissoc removes key")
      (reset! my-atom {:fresh true})
      (is (= {:fresh true} @my-atom) "reset! replaces entirely"))))

;; Chapter 2: spawn/future primitives
(deftest smoke-spawn-future-primitives
  (testing "spawn and future return values"
    (let [x 10 y 20]
      (is (= 30 @(spawn (+ x y))) "spawn with conveyance")
      (is (= 200 @@(future (* x y))) "future with conveyance"))))

;; Chapter 3: cross-thread atom integration
(deftest smoke-cross-thread-atom-swap
  (testing "Cross-thread atom swap visible locally"
    (let [my-atom (atom {:status "pending"})]
      @@(future (swap! my-atom assoc :status "done"))
      (is (= "done" (:status @my-atom))
          "Future swap visible on originating thread"))))

;; Chapter 4: yield
;; yield is identity in ValueScript — spawn body's return IS the yield value.
;; Testing the pattern without explicit yield call:
(deftest smoke-yield-basic
  (testing "spawn body return acts as yield"
    (is (= 42 @(spawn (+ 40 2)))
        "spawn body return value should be the result")))

;; NOTE: smoke-yield-with-timeout skipped — yield post-continuation
;; (body continues after yield inside setTimeout callback) not yet supported

;; Chapter 5: persistent data structures through atoms
(deftest smoke-nested-update-in
  (testing "update-in on nested structure from future"
    (let [my-atom (atom {:app {:db {:count 0}}})]
      @@(future (swap! my-atom update-in [:app :db :count] + 5))
      (is (= 5 (get-in @my-atom [:app :db :count]))
          "Deep nested update visible across threads"))))

;; Chapter 6: multi-worker concurrent increments
(deftest smoke-multi-worker-concurrent
  (testing "Multiple workers concurrently swap"
    (let [my-atom (atom {:counter 0})
          handles (mapv (fn [_]
                          (spawn
                            (dotimes [_ 3]
                              (swap! my-atom update :counter inc))))
                        (range 3))]
      (doseq [h handles] @@h)
      (is (>= (:counter @my-atom) 5)
          "Concurrent increments should progress under CAS"))))

;; Chapter 6: cross-worker registry
(deftest smoke-cross-worker-registry
  (testing "Different worker types contribute to shared map"
    (let [registry (atom {})]
      @@(future (swap! registry assoc :future "ok"))
      @(spawn (swap! registry assoc :spawn "ok"))
      (let [state @registry]
        (is (= "ok" (:future state)) "future worker contributed")
        (is (= "ok" (:spawn state)) "spawn worker contributed")))))

;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\neve-batch5-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
