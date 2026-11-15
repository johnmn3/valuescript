;; gaps: TL-02 · constraints: L16/C5
(ns tl-02d-coordinator-lease-test
  "tl-02d coordinator-lease (L16 C5) — the reader lease, no network and no host (the credentials rows went with
   fetch-credentials: B-creds, WIRE.md §8 — a client holds no store secret). Every deref
   answers a lease id and it is a FRESH one each time (a reader is a lease); release-reader posts that id to the
   domain's /release-reader and answers :status ok — and answers it when the broker refuses (a release is
   best-effort: a lease that cannot be released expires on the broker's side, it is never an error here); the
   credentials come back as the five-field map and are cached per endpoint and domain.

   Rewritten from the first-round version, which tested a mutual-exclusion lease (`:acquire-lease`, `\"contended\"`,
   `:advance-clock-ms`) that the coordinator wire has never had: VSv1's `lease-id` is the reader lease a deref
   returns (VSv1 test/vs/net/coordinator_test.vs @ 1b37d45e: deref-empty-atom-test, release-reader-test,
   fetch-credentials-test, credential-cache-test). Expiry of a lease is the broker's clock, so it is the broker's test."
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

(deftest tl-02d-every-deref-holds-a-fresh-lease
  (let [{cfg :cfg state :state} (broker-config)
        a (:lease-id (c/deref-atom cfg))
        b (:lease-id (c/deref-atom cfg))]
    (is (and (string? a) (string? b)) "a deref answers a lease id")
    (is (not= a b) "a fresh lease each time")
    (is (= [a b] (:leases (deref state))) "the broker holds both")))

(deftest tl-02d-release-posts-the-lease-id
  (let [{cfg :cfg state :state} (broker-config)
        held (:lease-id (c/deref-atom cfg))]
    (is (= {:status "ok"} (c/release-reader cfg held)))
    (is (= [held] (:released (deref state))) "the broker received exactly the lease the reader held")))

(deftest tl-02d-release-is-best-effort
  (let [{cfg :cfg} (broker-config {:release-status 503})]
    (is (= {:status "ok"} (c/release-reader cfg "lease-1")) "a refused release is still :status ok, never a throw")))
