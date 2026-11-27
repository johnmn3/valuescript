(ns net-wire-dialect-test
  "vs.net.coordinator pinned to the network atom's public protocol (eve's doc/network-atoms/WIRE.md): the client
   against net-wire-stand-in/wire-broker, whose shapes are WIRE.md §2's field for field. Every expected value below
   comes from the protocol, never from the client: the request bodies the client sends carry old_key / new_key (never
   root_key / new_root_key), a 409 is read from current_key / current_epoch, a 403 from reason / detail, an existing
   atom's create answers its epoch, and the skeleton blob's counts are little-endian (§4)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.base.net.wire :as c]
            [vs.net.s3-sign :as s3]
            [net-wire-stand-in :as fx]))

(def ^:private base-config {:endpoint "https://broker.example" :domain-id "d1" :atom-id "a1" :api-key "key-1"})

(defn- broker
  ([] (broker {}))
  ([opts]
   (let [b (fx/wire-broker (merge {:api-key "key-1"} opts))]
     {:cfg (assoc base-config :fetch (:fetch b)) :state (:state b)})))

(defn- last-request [state] (last (:requests (deref state))))

(def sha-a "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
(def sha-b "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")

(deftest dialect-lifecycle
  (let [{cfg :cfg state :state} (broker)]
    (testing "deref before create is a 404 {status not-found} (§2), thrown with its status"
      (let [e (try (c/deref-atom cfg) nil (catch Exception e e))]
        (is (some? e))
        (is (= 404 (:status (ex-data e))))
        (is (= "not-found" (get (:body (ex-data e)) "status")))))
    (testing "create answers {status ok epoch 0} (§2) and the body names the atom"
      (is (= {:status "ok" :epoch 0} (c/create-atom cfg)))
      (is (= "a1" (get (:body (last-request state)) "atom_id"))))
    (testing "deref of an empty atom: root_key nil, epoch 0, a lease with the 60 s TTL (§2)"
      (let [d (c/deref-atom cfg)]
        (is (nil? (:root-key d)))
        (is (= 0 (:epoch d)))
        (is (= "lease-1" (:lease-id d)))
        (is (= 60 (:lease-ttl d)))
        (is (nil? (:root-blob d)))))
    (testing "cas-root sends the protocol's field names (§2) and reads {status ok epoch}"
      (let [r (c/cas-root cfg {:old-key nil :new-key sha-a :root-blob "snap-1" :root-count 1 :retired-keys []})
            body (:body (last-request state))]
        (is (= {:status "ok" :epoch 1} r))
        (is (= "a1" (get body "atom_id")))
        (is (contains? body "old_key") "old_key is sent (nil for an empty atom)")
        (is (= sha-a (get body "new_key")))
        (is (= 1 (get body "root_count")))
        (is (= [] (get body "retired_keys")))
        (is (string? (get body "root_blob")) "root_blob rides as base64 text")
        (is (not (contains? body "root_key")) "never the root_key spelling")
        (is (not (contains? body "new_root_key")))))
    (testing "create of an existing atom answers ITS epoch (§2), which the client reads from the body"
      (is (= {:status "ok" :epoch 1} (c/create-atom cfg))))
    (testing "deref after a swap: the stored root_blob comes back decoded, root_count with it"
      (let [d (c/deref-atom cfg)]
        (is (= sha-a (:root-key d)))
        (is (= 1 (:epoch d)))
        (is (= (binary "snap-1") (:root-blob d)) "a binary of the stored bytes")
        (is (= 1 (:root-count d)))))
    (testing "a stale CAS is a 409 (§2): current_key, current_epoch, the stored blobs; nothing swapped"
      (let [r (c/cas-root cfg {:old-key nil :new-key sha-b :root-blob "snap-2" :root-count 2 :retired-keys []})]
        (is (= "conflict" (:status r)))
        (is (= sha-a (:current-key r)))
        (is (= 1 (:current-epoch r)))
        (is (= (binary "snap-1") (:root-blob r)))
        (is (= sha-a (get-in (deref state) [:atoms "a1" :root_key])))
        (is (= 1 (:conflicts (deref state))))))
    (testing "retired_keys reach the broker's collection queue at the new epoch (§2)"
      (c/cas-root cfg {:old-key sha-a :new-key sha-b :root-blob "snap-2" :root-count 2 :retired-keys [sha-a]})
      (is (= [[2 sha-a]] (get-in (deref state) [:atoms "a1" :retired]))))
    (testing "release-reader sends {lease_id} (§2) and the broker drops the lease"
      (let [d (c/deref-atom cfg)]
        (is (= {:status "ok"} (c/release-reader cfg (:lease-id d))))
        (is (= (:lease-id d) (get (:body (last-request state)) "lease_id")))
        (is (not (contains? (:leases (deref state)) (:lease-id d))))))))

(deftest dialect-denied
  (let [{cfg :cfg state :state} (broker {:deny-cas (fn [body] (when (= "forbidden" (get body "new_key"))
                                                                {:reason "spec-write-denied" :detail "path /secret"}))})]
    (c/create-atom cfg)
    (testing "a 403 {status denied reason detail} (§2) is read as :status denied with its reason and detail"
      (let [r (c/cas-root cfg {:old-key nil :new-key "forbidden" :root-blob "x" :root-count 1})]
        (is (= "denied" (:status r)))
        (is (= "spec-write-denied" (:reason r)))
        (is (= "path /secret" (:detail r)))
        (is (nil? (get-in (deref state) [:atoms "a1" :root_blob])) "nothing was written")))))

(deftest dialect-auth
  (let [{cfg :cfg} (broker {:api-key "other"})]
    (testing "a wrong bearer is a 401, thrown"
      (let [e (try (c/create-atom cfg) nil (catch Exception e e))]
        (is (= 401 (:status (ex-data e))))))))

(deftest dialect-presign
  (let [{cfg :cfg state :state} (broker)]
    (c/reset-presign-cache!)
    (testing "/presign (§2, §8): {keys mode ttl} -> {urls {hex url} ttl}; the client reads the map"
      (let [urls (c/presign cfg "write" [sha-a sha-b] 120)
            body (:body (last-request state))]
        (is (= [sha-a sha-b] (get body "keys")))
        (is (= "write" (get body "mode")))
        (is (= 120 (get body "ttl")))
        (is (= #{sha-a sha-b} (set (keys urls))))
        (is (every? (fn [u] (and (string? u) (clojure.string/includes? u "X-Amz-Signature="))) (vals urls)))))
    (c/reset-presign-cache!)))

(deftest dialect-renew-lease
  (let [{cfg :cfg} (broker)]
    (c/create-atom cfg)
    (testing "renew-lease of a live lease answers {status ok lease_ttl 60} (§2)"
      (let [d (c/deref-atom cfg)]
        (is (= {:status "ok" :lease-ttl 60} (c/renew-lease cfg (:lease-id d))))))
    (testing "an unknown or expired lease is a 404 {status not-found}, read as an answer"
      (is (= {:status "not-found"} (c/renew-lease cfg "lease-none"))))))

(defn- bytes-of [b] (mapv (fn [i] (binary-ubyte b i)) (range (count b))))   ; a binary's bytes (U1b: blobs are binaries)

(deftest dialect-skeleton-blob
  (testing "the SKEL blob (§4): the magic as the bytes S K E L, the counts
            little-endian u32 at +8 and +12, the prior SHAs from +16, the branch SHAs after them"
    (let [b (bytes-of (c/build-skeleton [sha-a] [sha-b sha-a]))]
      (is (= [0x53 0x4B 0x45 0x4C] (subvec b 0 4)) "magic bytes")
      (is (= [1 0 0 0] (subvec b 8 12)) "num_prior = 1, little-endian")
      (is (= [2 0 0 0] (subvec b 12 16)) "num_branch = 2, little-endian")
      (is (= (s3/hexToBytes sha-a) (subvec b 16 48)) "the prior SHA")
      (is (= (s3/hexToBytes sha-b) (subvec b 48 80)) "the first branch SHA")
      (is (= 112 (count b)))
      (is (= {:version 1 :prior-shas [sha-a] :branch-shas [sha-b sha-a]} (c/parse-skeleton b)) "and it parses back"))))
