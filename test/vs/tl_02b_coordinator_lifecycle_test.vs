;; gaps: TL-02 · constraints: L16/C5
(ns tl-02b-coordinator-lifecycle-test
  "tl-02b coordinator-atom-lifecycle (L16 C5) — the coordinator client's pure core, no network and no host: the
   VSv1 lifecycle contracts (create is idempotent; a fresh atom derefs to an epoch, a lease id and a nil root; a
   CAS'd root is the next deref's; deref of an atom that was never created and a request with the wrong bearer both
   THROW; release answers ok) against `tl-fixtures/stub-broker`, the in-memory broker the client's documented
   `:fetch` seam takes — plus the codecs the lifecycle rides on (the skeleton blob, base64), which have no seam at all.

   Rewritten from the first-round version, which called a `js/fetch` stub that does not exist and an `:acquire-lease`
   option the coordinator never had. The wire's other half — the host's `fetch` op against a live broker — is L14 G6.
   VSv1 contract: test/vs/net/coordinator_test.vs @ 1b37d45e (create-atom-test, create-idempotent-test,
   deref-empty-atom-test, deref-response-shape-test, release-reader-test, sync-deref-test, deref-nonexistent-test,
   auth-failure-test, skeleton-parse-test, skeleton-round-trip-test, base64-round-trip-test)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.base.net.wire :as c]
            [tl-fixtures :as fx]))

(def ^:private base-config
  {":endpoint" "https://coord.test" ":domain-id" "d1" ":atom-id" "a1" ":api-key" "test-key"})

(defn- with-broker
  ([] (with-broker {}))
  ([opts]
   (let [b (fx/stub-broker (merge {:api-key "test-key"} opts))]
     {:cfg (assoc base-config :fetch (:fetch b)) :state (:state b)})))

(deftest tl-02b-create-is-idempotent
  (let [{cfg :cfg} (with-broker)]
    (is (= {:status "ok" :epoch 0} (c/create-atom cfg)) "create answers :status ok")
    (is (= {:status "ok" :epoch 0} (c/create-atom cfg)) "the same create twice is the same answer")))

(deftest tl-02b-deref-of-a-fresh-atom
  (let [{cfg :cfg} (with-broker)
        _ (c/create-atom cfg)
        d (c/deref-atom cfg)]
    (is (number? (:epoch d)))
    (is (string? (:lease-id d)))
    (is (nil? (:root-key d)) "a fresh atom has no root key")
    (is (= #{:root-key :root-blob :atom-blob :epoch :lease-id :lease-ttl :root-count :skeleton-blob :skeleton-sha
             :freelist-sha :freelist-blob :graft-sha}
           (set (keys d)))
        "the response shape: every documented field is present")))

(deftest tl-02b-atom-lifecycle
  (testing "create -> deref -> cas -> deref returns the last written root -> release"
    (let [{cfg :cfg} (with-broker)]
      (is (= "ok" (:status (c/create-atom cfg))))
      (let [d1 (c/deref-atom cfg)
            cas (c/cas-root cfg {:old-key (:root-key d1) :new-key "root-key-2" :root-blob "xyz" :root-count 1})]
        (is (= "ok" (:status cas)) "CAS update succeeds")
        (let [d2 (c/deref-atom cfg)]
          (is (= "root-key-2" (:root-key d2)) "deref returns the last written root key")
          (is (= 1 (:root-count d2)))
          (is (> (:epoch d2) (:epoch d1)) "the epoch moved with the swap"))
        (is (= "ok" (:status (c/release-reader cfg (:lease-id d1)))) "release answers :status ok")))))

(deftest tl-02b-deref-nonexistent-throws
  (let [{cfg :cfg} (with-broker)]
    (is (thrown? Exception (c/deref-atom cfg)) "an atom that was never created: the broker's 404 is a throw, not a value")))

(deftest tl-02b-auth-failure-throws
  (let [{cfg :cfg} (with-broker)]
    (is (thrown? Exception (c/create-atom (assoc cfg ":api-key" "sk_live_bad_key_000"))) "a wrong bearer is a throw")))

;; ── the codecs ──────────────────────────────────────────────────────

(defn- ints [b] (mapv (fn [i] (binary-ubyte b i)) (range (count b))))   ; a binary's bytes (U1b: blobs are binaries)

(deftest tl-02b-skeleton-parse
  ;; the counts little-endian, as production reads them (coordinator.cljs:242-268; eve's doc/network-atoms/WIRE.md §4)
  (let [hdr [0x53 0x4B 0x45 0x4C  1 0 0 0  0 0 0 0  2 0 0 0]
        blob (vec (concat hdr (repeat 32 0xAA) (repeat 32 0xBB)))
        p (c/parse-skeleton blob)]
    (is (some? p))
    (is (= 1 (:version p)))
    (is (= [] (:prior-shas p)))
    (is (= [(apply str (repeat 32 "aa")) (apply str (repeat 32 "bb"))] (:branch-shas p)))
    (is (nil? (c/parse-skeleton (subvec blob 0 15))) "shorter than its header: nil")
    (is (nil? (c/parse-skeleton (assoc blob 0 0x00))) "no SKEL magic: nil")
    (is (nil? (c/parse-skeleton (subvec blob 0 (- (count blob) 1)))) "shorter than its counts promise: nil")))

(deftest tl-02b-skeleton-round-trip
  (let [prior [(str "aaaa" (apply str (repeat 60 "0")))]
        branch [(str "bbbb" (apply str (repeat 60 "0"))) (str "cccc" (apply str (repeat 60 "0")))]
        parsed (c/parse-skeleton (c/build-skeleton prior branch))]
    (is (= 1 (:version parsed)))
    (is (= prior (:prior-shas parsed)))
    (is (= branch (:branch-shas parsed)))
    (is (= {:version 1 :prior-shas [] :branch-shas []} (c/parse-skeleton (c/build-skeleton [] []))) "empty skeleton")))

(deftest tl-02b-base64-round-trip
  (testing "RFC 4648 section 10 vectors"
    (doseq [[plain b64] [["" ""] ["f" "Zg=="] ["fo" "Zm8="] ["foo" "Zm9v"] ["foob" "Zm9vYg=="]
                         ["fooba" "Zm9vYmE="] ["foobar" "Zm9vYmFy"]]]
      (is (= b64 (c/base64-encode plain)) (str "encode " (pr-str plain)))
      (is (= (binary plain) (c/base64-decode b64)) (str "decode " (pr-str b64)))))
  (testing "binary bytes survive the round trip"
    (let [orig [1 2 3 255 0 128 64]
          b64 (c/blobToBase64 orig)]
      (is (string? b64))
      (is (= orig (ints (c/base64ToBlob b64)))))))
