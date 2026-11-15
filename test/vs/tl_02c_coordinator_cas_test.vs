;; gaps: TL-02 · constraints: L16/C5
(ns tl-02c-coordinator-cas-test
  "tl-02c coordinator-cas (L16 C5) — compare-and-swap on the coordinator's root key, no network and no host.
   A CAS with the current key swaps and answers :status ok with the new epoch; a CAS with a stale key answers
   :status \"conflict\" carrying the current key and does NOT swap; and a retry loop over that CAS loses no update
   when writers interleave: N clients each increment M times through a deterministic scheduler — every round, every
   unfinished client reads, then every unfinished client CASes — so all but one CAS of a round conflict and retry,
   and the root count ends at exactly N x M with conflicts observed (a read-apply-blind-write would end below it;
   the gap doc's section 8 `swap!` finding).

   Rewritten from the first-round version, whose workers were `future`s behind a spin barrier on a `js/fetch` stub: a
   barrier spin hangs a host that runs a future to completion at its creation (the serial leg), and the stub did not
   exist. Interleaving is the broker's own contract, so it is scheduled, not raced; the racing half (real workers over
   the coordinator wire) is L14 G6 and the mesh legs. VSv1 contract: test/vs/net/coordinator_test.vs @ 1b37d45e
   (cas-root-success-test, cas-root-conflict-test)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.net.coordinator :as c]
            [tl-fixtures :as fx]))

(def ^:private base-config
  {":endpoint" "https://coord.test" ":domain-id" "d1" ":atom-id" "a1" ":api-key" "test-key"})

(defn- broker-config
  ([] (broker-config {}))
  ([opts]
   (let [b (fx/stub-broker (merge {:api-key "test-key"} opts))
         cfg (assoc base-config :fetch (:fetch b))]
     (c/create-atom cfg)
     {:cfg cfg :state (:state b)})))

(deftest tl-02c-cas-success-then-conflict
  (let [{cfg :cfg state :state} (broker-config)
        d (c/deref-atom cfg)
        ok (c/cas-root cfg {:old-key (:root-key d) :new-key "k1" :root-blob "xyz" :root-count 1})]
    (is (= "ok" (:status ok)) "a CAS with the current key succeeds")
    (is (number? (:epoch ok)))
    (let [stale (c/cas-root cfg {:old-key (:root-key d) :new-key "k2" :root-blob "xyz" :root-count 2})]
      (is (= "conflict" (:status stale)) "a CAS with the stale key conflicts")
      (is (= "k1" (:current-key stale)) "and carries the current key")
      (is (= "k1" (:root-key (deref state))) "the conflicting CAS swapped nothing"))))

(defn- cas-increment-schedule
  "n clients x m increments, scheduled in rounds (every unfinished client reads, then every unfinished client CASes);
   the number of CAS attempts made"
  [cfg n m]
  (loop [done (vec (repeat n 0)) attempts 0]
    (if (every? (fn [x] (>= x m)) done)
      attempts
      (let [live (filter (fn [i] (< (nth done i) m)) (range n))
            reads (mapv (fn [i] [i (c/deref-atom cfg)]) live)
            [done2 attempts2]
            (reduce (fn [[dn at] [i d]]
                      (let [r (c/cas-root cfg {:old-key (:root-key d) :new-key (str "r" (inc (:root-count d)))
                                               :root-blob "x" :root-count (inc (:root-count d))})]
                        [(if (= "ok" (:status r)) (assoc dn i (inc (nth dn i))) dn) (inc at)]))
                    [done attempts] reads)]
        (recur done2 attempts2)))))

(deftest tl-02c-coordinator-cas-no-lost-updates
  (testing "N clients x M CAS increments, interleaved, lose no update"
    (let [n 4 m 10
          {cfg :cfg state :state} (broker-config)
          attempts (cas-increment-schedule cfg n m)
          s (deref state)]
      (is (= (* n m) (:root-count s)) "every increment landed: no lost updates")
      (is (= (* n m) (:cas-ok s)) "exactly N x M CASes were accepted")
      (is (> (:conflicts s) 0) "writers really interleaved: conflicts were observed and retried")
      (is (= attempts (+ (:cas-ok s) (:conflicts s))) "every attempt was accepted or refused")))
  (testing "a competing writer between a client's read and its CAS is a conflict, retried to success"
    (let [intruded (atom false)
          {cfg :cfg state :state}
          (broker-config {:before-cas (fn [st]
                                        (when (not (deref intruded))
                                          (reset! intruded true)
                                          (swap! st assoc :root-key "intruder" :root-count 100)))})
          step (fn []
                 (let [d (c/deref-atom cfg)
                       r (c/cas-root cfg {:old-key (:root-key d) :new-key (str "r" (inc (:root-count d)))
                                          :root-blob "x" :root-count (inc (:root-count d))})]
                   (:status r)))]
      (is (= "conflict" (step)) "the first attempt lost to the intruder")
      (is (= "ok" (step)) "the retry read the intruder's root and won")
      (is (= 101 (:root-count (deref state))) "the intruder's write and the retry's both stand"))))
