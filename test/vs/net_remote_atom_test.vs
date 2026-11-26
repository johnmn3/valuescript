(ns net-remote-atom-test
  "P3 / P6 / P11: the network atom against a broker shaped by the public protocol (net-wire-stand-in/wire-broker, eve's
   doc/network-atoms/WIRE.md) and an in-memory object store behind its presigned URLs: the swap loop's ok,
   409-then-ok, 403 (thrown once, no retry) and the retry bound; the snapshot as the root blob and as the blob under
   the root key; no atom_blob in any request (P6); the lease held, renewed and released (P11)."
  (:require [clojure.test :refer [deftest testing is]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.net.coordinator :as coord]
            [vs.net.snapshot :as snap]
            [eve.net.snapshot :as esnap]
            [vs.net.remote-atom :as ra]
            [vs.net.graft :as graft]
            [vs.net.walk :as walk]
            [vs.net.bytes :as bytes]
            [net-wire-stand-in :as fx]))

(defn- setup
  "[handle broker-state store slept] over a fresh broker + store; opts to wire-broker"
  ([] (setup {}))
  ([opts]
   (coord/reset-presign-cache!)
   (let [b (fx/wire-broker (merge {:api-key "key-1"} opts))
         store (fx/memory-store)
         slept (atom [])
         fetch (fx/with-store (:fetch b) store)
         cfg {:endpoint "https://broker.example" :domain-id "d1" :atom-id "a1" :api-key "key-1" :fetch fetch
              :sleep-fn (fn [ms] (swap! slept conj ms))}]
     (coord/create-atom cfg)
     [(ra/remote-atom cfg) (:state b) store slept])))

(defn- blob-value
  "the value a root blob names, as a reader reads it: eve's VSNP snapshot (what vs.net.remote-atom writes, eve.net.snapshot),
   each collection decoded from its block in `store`"
  [store blob]
  (let [objs (deref (:objects store))]
    (esnap/value-of (bytes/ints blob) (fn [k] (bytes/ints (get objs k))))))

(defn- blob-keys
  "the top-level keys a root blob names (its entries; no block read)"
  [blob]
  (set (map first (esnap/entries (bytes/ints blob)))))

(defn- cas-bodies [state]
  (mapv :body (filter (fn [r] (str/ends-with? (:url r) "/cas-root")) (:requests (deref state)))))

(deftest deref-and-swap
  (let [[a state store slept] (setup)]
    (testing "an empty atom derefs to {}"
      (is (= {} (ra/deref a))))
    (testing "swap! commits f's value: the broker holds the root key = sha256 of the snapshot it stored, epoch 1"
      (is (= {:n 1} (ra/swap! a assoc :n 1)))
      (let [row (get-in (deref state) [:atoms "a1"])
            blob (coord/base64-decode (:root_blob row))]
        (is (= 1 (:epoch row)))
        (is (= (snap/root-key blob) (:root_key row)) "root_key is the content address of root_blob")
        (is (= {:n 1} (blob-value store blob)))
        (is (= 1 (:root_count row)))))
    (testing "the snapshot was uploaded to the store under the root key, after a HEAD (the dedup); the value's blocks and
              the graft beside it, each once"
      (let [root (get-in (deref state) [:atoms "a1" :root_key])
            log (deref (:log store))
            puts (map :key (filter (fn [e] (= "PUT" (:method e))) log))]
        (is (contains? (deref (:objects store)) root))
        ;; a batch (blob-io/upload-all): every block's HEAD, then a PUT of each the HEADs did not find
        (let [at (fn [m] (first (keep-indexed (fn [i e] (when (= e {:method m :key root}) i)) log)))]
          (is (and (at "HEAD") (at "PUT") (< (at "HEAD") (at "PUT"))) "the root key's HEAD, then its PUT"))
        (is (= (count puts) (count (distinct puts))) "no blob PUT twice")
        (is (every? (fn [k] (= 64 (count k))) puts) "every key a bare 64-hex SHA")))
    (testing "deref reads it back; a second swap retires the old root key"
      (is (= {:n 1} (ra/deref a)))
      (let [old (get-in (deref state) [:atoms "a1" :root_key])]
        (is (= {:n 2} (ra/swap! a update :n inc)))
        (let [retired (get-in (deref state) [:atoms "a1" :retired])]
          (is (= [2 old] (first retired)) "the old root is retired at the new epoch")
          (is (every? (fn [[e _]] (= 2 e)) retired) "nothing at the first swap: an empty atom uploaded nothing to retire")
          (is (< 1 (count retired)) "and the old value's top-level blocks with it (A10: every client rebuilds them alike)"))))
    (testing "reset! sets the value"
      (is (= {:x "y"} (ra/reset! a {:x "y"})))
      (is (= {:x "y"} (ra/deref a))))
    (testing "P6: no atom_blob, no witnesses in any cas-root body; old_key / new_key / root_blob / root_count / retired_keys are"
      (doseq [b (cas-bodies state)]
        (is (not (contains? b "atom_blob")))
        (is (not (contains? b "witnesses")))
        (is (every? (fn [k] (contains? b k)) ["old_key" "new_key" "root_blob" "root_count" "retired_keys" "graft_sha"]))))
    (testing "an uploaded value is not uploaded twice (HEAD 200 skips the PUT): only the new graft is PUT"
      (let [root (get-in (deref state) [:atoms "a1" :root_key])
            before (count (deref (:log store)))]
        (ra/reset! a {:x "y"})
        (let [new-log (drop before (deref (:log store)))
              puts (filter (fn [e] (= "PUT" (:method e))) new-log)
              gsha (get (last (cas-bodies state)) "graft_sha")]
          (is (some (fn [e] (= e {:method "HEAD" :key root})) new-log) "the same value: the same key, already there")
          (is (= [gsha] (mapv :key puts)) "nothing PUT but this attempt's graft"))))
    (is (= [] (deref slept)) "no conflict, no backoff")))

(deftest conflict-retries-then-wins
  (let [bumps (atom 0)
        [a state store slept] (setup {:before-cas (fn [st] (when (zero? (deref bumps))
                                                              (swap! bumps inc)
                                                              ;; a racer moved the root between our deref and our CAS
                                                              (swap! st assoc-in [:atoms "a1" :root_key] "racer")))})]
    (is (= {:n 1} (ra/swap! a assoc :n 1)) "the first attempt conflicts (409), the second wins")
    (is (= 1 (:conflicts (deref state))))
    (is (= 2 (count (cas-bodies state))))
    (is (= 1 (count (deref slept))) "one backoff")
    (let [ms (first (deref slept))]
      (is (and (>= ms 5) (<= ms 15)) (str "attempt 0: 10 ms * (0.5 + rand) — " ms)))
    (is (nil? (get (first (cas-bodies state)) "old_key")) "the first CAS read nil (empty), the racer wrote in between")
    (is (= "racer" (get (second (cas-bodies state)) "old_key")) "the retry re-read the racer's root and CASed from it")))

(defn- racer-graft!
  "puts a racer's graft in the store (a winner that retired `retired`) and points the atom row at it: the before-cas
   hook of a racer that won between our deref and our CAS"
  [st store retired]
  (let [g (graft/encode {:old-root nil :new-root (apply str (repeat 64 "a")) :epoch 1 :branch [] :blobs [] :retired retired})
        gsha (bytes/hex (vs.core/rt-crypto-sha256 g))]
    (swap! (:objects store) assoc gsha g)
    (swap! st (fn [m] (-> m (assoc-in [:atoms "a1" :root_key] "racer") (assoc-in [:atoms "a1" :graft_sha] gsha))))))

(deftest a-disjoint-winner-is-retried-at-once
  (testing "P7: the racer's graft retired nothing this attempt read — the retry runs at once, no backoff"
    (let [bumps (atom 1)   ;; disarmed while the value is set up
          store-box (atom nil)
          [a state store slept] (setup {:before-cas (fn [st] (when (zero? (deref bumps))
                                                               (swap! bumps inc)
                                                               (racer-graft! st (deref store-box) [(bytes/hex (vs.core/rt-crypto-sha256 "unrelated"))])))})]
      (reset! store-box store)
      (ra/reset! a {:n 0 :m 0})
      (reset! bumps 0)
      (is (= {:n 1 :m 0} (ra/swap! a update :n inc)))
      (is (= [] (deref slept)) "graftable: no backoff")
      (is (= 1 (:conflicts (deref state)))))))

(deftest an-overlapping-winner-backs-off
  (testing "P7: the racer's graft retired the node this attempt's lookup of :n ended in — back off"
    (let [bumps (atom 1)
          store-box (atom nil)
          node (atom nil)
          [a state store slept] (setup {:before-cas (fn [st] (when (zero? (deref bumps))
                                                               (swap! bumps inc)
                                                               (racer-graft! st (deref store-box) [(deref node)])))})]
      (reset! store-box store)
      (ra/reset! a {:n 0})
      ;; the node a lookup of :n ends in: the old top-level map's one hamt node (every client rebuilds the same one)
      (let [w (walk/walk-all (ra/deref a) (fn [_] false))]
        (reset! node (some (fn [[k kind]] (when (= kind :hamt-node) k)) (:kinds w))))
      (reset! bumps 0)
      (is (= {:n 1} (ra/swap! a update :n inc)))
      (is (= 1 (count (deref slept))) "not graftable: one backoff"))))

(deftest denied-throws-once
  (let [[a state store slept] (setup {:deny-cas (fn [body] (when (contains? (blob-keys (coord/base64-decode (get body "root_blob"))) :secret)
                                                            {:reason "spec-write-denied" :detail "path /secret"}))})]
    (let [e (try (ra/swap! a assoc :secret 1) nil (catch Exception e e))]
      (is (some? e))
      (is (= :policy-denied (:type (ex-data e))))
      (is (= "spec-write-denied" (:reason (ex-data e))))
      (is (= "path /secret" (:detail (ex-data e))))
      (is (str/starts-with? (ex-message e) "swap! denied: spec-write-denied")))
    (is (= 1 (count (cas-bodies state))) "one CAS, no retry")
    (is (= [] (deref slept)))
    (is (nil? (get-in (deref state) [:atoms "a1" :root_key])) "nothing written")
    (is (= {:ok 1} (ra/swap! a assoc :ok 1)) "the handle is usable after a deny")))

(deftest retries-are-bounded
  (let [[a state store slept] (setup {:before-cas (fn [st] (swap! st update-in [:atoms "a1" :root_key] str "x"))})
        e (try (ra/swap! a assoc :n 1) nil (catch Exception e e))]
    (is (some? e))
    (is (= :retries-exhausted (:type (ex-data e))))
    (is (= 50 (count (cas-bodies state))) "MAX-RETRIES attempts")
    (is (= 50 (count (deref slept))))
    (is (every? (fn [ms] (<= ms 3000)) (deref slept)) "the backoff is capped at 2000 ms * 1.5")))

(deftest the-lease-is-held
  (let [[a state store slept] (setup)]
    (testing "a deref holds its lease on the handle; the next deref takes a new one and releases the first"
      (ra/deref a)
      (let [l1 (:lease-id (deref (:state a)))]
        (is (string? l1))
        (is (contains? (:leases (deref state)) l1))
        (ra/deref a)
        (let [l2 (:lease-id (deref (:state a)))]
          (is (not= l1 l2))
          (is (= [l1] (:released (deref state))) "the first lease released")
          (is (contains? (:leases (deref state)) l2)))))
    (testing "renew!: fresh within 40 s; forced, the broker renews it (WIRE.md §2); a lease the broker no longer
              holds answers 404 → :lost and the handle drops it"
      (is (= :fresh (ra/renew! a)))
      (is (= :renewed (ra/renew! a true)))
      (swap! state update :leases dissoc (:lease-id (deref (:state a))))
      (is (= :lost (ra/renew! a true)))
      (is (nil? (:lease-id (deref (:state a)))))
      (is (= 2 (count (:released (deref state)))) "a lost lease is released, best-effort"))
    (testing "release! releases; a swap! releases its lease after the CAS"
      (ra/deref a)
      (let [l (:lease-id (deref (:state a)))]
        (ra/release! a)
        (is (nil? (:lease-id (deref (:state a)))))
        (is (= l (last (:released (deref state))))))
      (ra/swap! a assoc :n 1)
      (is (nil? (:lease-id (deref (:state a)))))
      (is (empty? (:leases (deref state))) "no lease left on the broker"))))

(deftest swap-on-an-unknown-atom-creates-it
  (let [b (fx/wire-broker {:api-key "key-1"})
        store (fx/memory-store)
        cfg {:endpoint "https://broker.example" :domain-id "d1" :atom-id "fresh" :api-key "key-1"
             :fetch (fx/with-store (:fetch b) store) :sleep-fn (fn [_] nil)}
        a (ra/remote-atom cfg)]
    (coord/create-atom cfg)
    (is (= {:v 1} (ra/swap! a assoc :v 1)))
    (is (= 1 (get-in (deref (:state b)) [:atoms "fresh" :epoch])))))
