;; vs-test-timeout: 1200 — a program composing eve (served from its records); eve_deref_test.vs measured 7.5-11.8 min at one worker on a 4-core box, 2026-11-27
(ns eve-net-atom-iatom-test
  "clojure.core's reset!, swap!, compare-and-set!, swap-vals! and reset-vals! on eve's types that implement
   clojure.lang.IAtom / IAtom2: eve.net.atom's NetAtom (vs.atom/at's :net rung, over a broker and store stood in in
   process, as shape_int64_test.vs does), and a host-deftype of the same shape. eve's VS types adapter keeps IAtom /
   IAtom2 as written beside their translation (eve.types vs-core-interfaces, eve b95a2f0c), and VS's core calls a
   deftype's .reset / .swap / .compareAndSet / .swapVals / .resetVals (core.vs prog-h-iatom; iatom_type_test.vs).
   MEASURED before (2026-12-08, pair 919a8118, wasmtime leg; docs/receipts/2026-12-04-maintenance/rerun251.txt:215):
   (reset! w {:big 4294967296}) of a NetAtom threw its cast error and ended the program — translated only, IAtom became
   ISwap / IReset, which eve.core does not define, so the type had no IAtom method, and core took kernel atoms only.
   The expected values are clojure.core's contract on an IAtom (reset! answers the value set, swap! the value swapped
   in, compare-and-set! eve.net.atom's by-value compare)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.atom :as va]
            [eve.deftype-proto.macros :as eve]))

;; ── the broker and store, in process (shape_int64_test.vs's, with no rows to start) ──────────────────────────────
(def ^:private objects (atom {}))
(def ^:private rows (atom {}))

(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})

(defn- atom-id [url] (second (re-find #"/atoms/(.+)/[^/]+$" url)))

(defn- broker [url init]
  (let [id (atom-id url)
        body (let [b (:body init)] (if (and (string? b) (pos? (count b))) (json/read-str b) {}))
        row (get @rows id)]
    (cond
      (str/ends-with? url "/deref")
      (reply 200 (cond-> {"root_key" (:root-key row) "epoch" (or (:epoch row) 0) "lease_id" (str "lease-" id) "lease_ttl" 60}
                   (:root-blob row) (assoc "root_blob" (:root-blob row))))
      (str/ends-with? url "/cas-root")
      (if (= (get body "old_key") (:root-key row))
        (let [e (inc (or (:epoch row) 0))]
          (swap! rows assoc id {:root-key (get body "new_key") :root-blob (get body "root_blob") :epoch e})
          (reply 200 {"status" "ok" "epoch" e}))
        (reply 409 {"status" "conflict" "current_key" (:root-key row) "current_epoch" (:epoch row)}))
      :else (reply 200 {"status" "ok"}))))

(defn- store [url init]
  (let [k (last (str/split (first (str/split url #"\?")) #"/"))
        method (or (:method init) "GET")]
    (cond
      (= method "PUT") (do (swap! objects assoc k (:body init)) {:status 200 :headers {} :body ""})
      (= method "HEAD") {:status (if (contains? @objects k) 200 404) :headers {} :body ""}
      :else (let [o (get @objects k)] (if (nil? o) {:status 404 :headers {} :body ""} {:status 200 :headers {} :body o})))))

(defn- request [req]
  (let [url (:url req) init {:method (:method req) :headers (:headers req) :body (:body req)}]
    (cond
      (str/starts-with? url "https://store.example/") (store url init)
      (str/ends-with? url "/presign")
      (let [b (let [x (:body req)] (if (and (string? x) (pos? (count x))) (json/read-str x) {}))]
        (reply 200 {"urls" (into {} (map (fn [k] [k (str "https://store.example/bkt/" k)]) (get b "keys"))) "ttl" 300}))
      :else (broker url init))))

(defn- handle [id]
  (va/at {:rung :net :endpoint "https://broker.example" :domain-id "d1" :name id :api-key "k"
          :platform {:request request :sleep (fn [_] nil) :now-ms (fn [] 0) :seed 1}}))

(deftest a-net-atom-through-clojure-core
  (let [w (handle "n1")]
    (try
      (testing "reset!: the value set, committed on the broker"
        (is (= {:n 1} (reset! w {:n 1})))
        (is (= {:n 1} @w))
        (is (some? (:root-key (get @rows "n1"))))
        (is (= {:big 4294967296} (reset! w {:big 4294967296})))
        (is (= {:big 4294967296} @w)))
      (testing "swap!: each arity — (f) (f x) (f x y) (f x y & args)"
        (is (= {:n 0} (reset! w {:n 0})))
        (is (= {:n 1} (swap! w (fn [m] (update m :n inc)))))
        (is (= {:n 2} (swap! w update :n inc)))
        (is (= {:n 12} (swap! w update :n + 10)))
        (is (= {:n 12 :a 1 :b 2} (swap! w assoc :a 1 :b 2)))
        (swap! w dissoc :a :b)
        (is (= {:n 12} @w)))
      (testing "compare-and-set!: true on the current value, false on another"
        (is (true? (compare-and-set! w {:n 12} {:n 13})))
        (is (= {:n 13} @w))
        (is (false? (compare-and-set! w {:n 12} {:n 99})))
        (is (= {:n 13} @w)))
      (finally (va/release! w)))))

;; a host-deftype of the same shape, through eve.types' mapping with no network: IDeref / IAtom / IAtom2 as written
(eve/host-deftype Cell [state]
  clojure.lang.IDeref
  (deref [this] (clojure.core/deref state))
  clojure.lang.IAtom
  (swap [this f] (clojure.core/swap! state f))
  (swap [this f a] (clojure.core/swap! state f a))
  (swap [this f a b] (clojure.core/swap! state f a b))
  (swap [this f a b more] (apply clojure.core/swap! state f a b more))
  (compareAndSet [this o n] (clojure.core/compare-and-set! state o n))
  (reset [this v] (clojure.core/reset! state v))
  clojure.lang.IAtom2
  (swapVals [this f] (clojure.core/swap-vals! state f))
  (swapVals [this f a] (clojure.core/swap-vals! state f a))
  (swapVals [this f a b] (clojure.core/swap-vals! state f a b))
  (swapVals [this f a b more] (apply clojure.core/swap-vals! state f a b more))
  (resetVals [this v] (clojure.core/reset-vals! state v)))

(deftest an-eve-host-deftype-through-clojure-core
  (let [c (Cell. (atom 0))]
    (is (= 5 (reset! c 5)))
    (is (= 5 @c))
    (is (= 6 (swap! c inc)))
    (is (= 8 (swap! c + 2)))
    (is (= 11 (swap! c + 1 2)))
    (is (= 17 (swap! c + 1 2 3)))
    (is (= [17 18] (swap-vals! c inc)))
    (is (= [18 :k] (reset-vals! c :k)))
    (is (true? (compare-and-set! c :k :m)))
    (is (false? (compare-and-set! c :k :z)))
    (is (= :m @c))))
