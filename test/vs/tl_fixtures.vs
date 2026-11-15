(ns tl-fixtures
  "Shared fixtures for the test-ledger (tl-*) suite — docs/test-plans/test-ledger-test-plan.md §3.

   F7 deterministic payloads: a fixed-seed LCG byte generator. Same bytes
   every run; no entropy source in tests. Used by tl-01b/e (blob payloads)
   and referenced by the AES surface tests when that surface lands.

   L16 C5: `stub-broker`, an in-memory broker for the coordinator client's `:fetch` seam (tl-02b/c/d) — a
   STATEFUL stand-in (create, deref with a fresh lease each time, compare-and-swap on the root key, release-reader,
   credentials), so the lifecycle, the CAS and the lease contracts run with no network and no host."
  (:require [vs.cljs.json :as json]))

(def ^:private lcg-a 1103515245)
(def ^:private lcg-c 12345)
(def ^:private lcg-m 2147483648)

(defn prng-bytes
  "n deterministic pseudo-random bytes in [0,255] from a fixed LCG seed."
  [seed n]
  (loop [s seed i 0 acc []]
    (if (>= i n)
      acc
      (let [s2 (mod (+ (* lcg-a s) lcg-c) lcg-m)]
        (recur s2 (inc i) (conj acc (bit-and (quot s2 65536) 255)))))))

(defn prng-byte-string
  "n deterministic pseudo-random bytes as a byte string."
  [seed n]
  (apply str (map #(char %) (prng-bytes seed n))))

;; ── stub-broker (L16 C5) ────────────────────────────────────────────

(defn- ends? [s suffix]
  (let [n (count s) m (count suffix)]
    (and (>= n m) (= suffix (subs s (- n m))))))

(defn- reply [status m] {:status status :headers {} :body (json/write-str m)})

(defn stub-broker
  "An in-memory broker speaking the coordinator wire. Answers {:fetch f :state s}: f is the config's :fetch
   (a function [url init] -> {:status :headers :body}); s is an atom holding the broker's state
   {:created? :root-key :root-count :epoch :lease-seq :leases :released :conflicts :cas-ok :cred-fetches}.
   opts: :api-key — the bearer the broker accepts (default \"k\"; any other is a 401);
         :before-cas — a function of the state atom, run after a CAS request is parsed and before the broker compares
                       keys: a competing writer, so interleavings are deterministic;
         :release-status — the status /release-reader answers (default 200).
   /deref before /create is a 404 (no such atom); /deref answers a FRESH lease id every call; /cas-root swaps the root
   key when old_key is the current key (200, epoch + 1) and answers 409 with the current key otherwise."
  [opts]
  (let [state (atom {:created? false :root-key nil :root-count 0 :epoch 0 :lease-seq 0 :leases []
                     :released [] :conflicts 0 :cas-ok 0 :cred-fetches 0})
        good (str "Bearer " (get opts :api-key "k"))
        before (get opts :before-cas nil)
        f (fn [url init]
            (let [auth (get (:headers init) "Authorization")
                  body (:body init)
                  req (if (and (string? body) (> (count body) 0)) (json/read-str body) {})]
              (cond
                (not= auth good)
                (reply 401 {"error" "unauthorized"})

                (ends? url "/create")
                (do (swap! state assoc :created? true)
                    (reply 200 {"status" "ok"}))

                (ends? url "/deref")
                (if (:created? (deref state))
                  (let [s (swap! state (fn [m] (-> m
                                                   (update :lease-seq inc)
                                                   (update :leases conj (str "lease-" (inc (:lease-seq m)))))))]
                    (reply 200 {"root_key" (:root-key s) "epoch" (:epoch s) "root_count" (:root-count s)
                                "lease_id" (str "lease-" (:lease-seq s))}))
                  (reply 404 {"error" "no such atom"}))

                (ends? url "/cas-root")
                (do (when before (before state))
                    (let [s (deref state)]
                      (if (= (get req "old_key") (:root-key s))
                        (let [s2 (swap! state (fn [m] (-> m
                                                          (assoc :root-key (get req "new_key") :root-count (get req "root_count"))
                                                          (update :epoch inc)
                                                          (update :cas-ok inc))))]
                          (reply 200 {"epoch" (:epoch s2)}))
                        (do (swap! state update :conflicts inc)
                            (reply 409 {"current_key" (:root-key s) "current_epoch" (:epoch s)})))))

                (ends? url "/release-reader")
                (do (swap! state update :released conj (get req "lease_id"))
                    (reply (get opts :release-status 200) {}))

                (ends? url "/credentials")
                (do (swap! state update :cred-fetches inc)
                    (reply 200 {"access_key_id" "AK" "secret_access_key" "SK" "endpoint" "https://t3.test"
                                "bucket" "b" "region" "auto"}))

                :else (reply 404 {"error" "no route"}))))]
    {:fetch f :state state}))
