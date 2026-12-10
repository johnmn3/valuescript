(ns net-block-root-test
  "U6 (atom.broker aegis/docs/chat-peer/IMPL-PLAN.md): a network atom whose value is ONE tree (vs.atom/at :root :block)
   — the root key is the root block's reference (XXH3-128 address ‖ SHA-256 seal, eve.net.route), the root blob its
   stored blob — and whose CAS carries its :claim hook's bytes as `aegis`. The hook is handed the swap's graft, and
   its region opening is exactly the graft's blocks (U2-REGION-OPENING.md §2a). The writer is VS through the kernel's
   tree (vs.base.net.tree); every reader is a fresh handle over a broker and store stand-in."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [eve.net.bytes :as eb]
            [eve.net.route :as route]
            [vs.atom :as va]))

(def ^:private objects (atom {}))
(def ^:private rows (atom {}))
(def ^:private cas (atom []))      ;; every cas-root body, in order
(def ^:private seen (atom []))     ;; every claim hook's ctx, in order

(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})

(defn- atom-id [url] (second (re-find #"/atoms/([^/]+)/" url)))

(defn- broker [url body]
  (let [id (atom-id url) row (get @rows id)]
    (cond
      (str/ends-with? url "/deref")
      (reply 200 (cond-> {"root_key" (:root-key row) "epoch" (or (:epoch row) 0) "lease_id" (str "lease-" id)
                          "lease_ttl" 60}
                   (:root-blob row) (assoc "root_blob" (:root-blob row))))
      (str/ends-with? url "/cas-root")
      (do (swap! cas conj body)
          (if (= (get body "old_key") (:root-key row))
            (let [e (inc (or (:epoch row) 0))]
              (swap! rows assoc id {:root-key (get body "new_key") :root-blob (get body "root_blob") :epoch e})
              (reply 200 {"status" "ok" "epoch" e}))
            (reply 409 {"status" "conflict" "current_key" (:root-key row) "current_epoch" (:epoch row)})))
      :else (reply 200 {"status" "ok"}))))

(defn- store [req]
  (let [k (last (str/split (first (str/split (:url req) #"\?")) #"/"))]
    (case (or (:method req) "GET")
      "PUT" (do (swap! objects assoc k (:body req)) {:status 200 :headers {} :body ""})
      "HEAD" {:status (if (contains? @objects k) 200 404) :headers {} :body ""}
      (if-let [o (get @objects k)] {:status 200 :headers {} :body o} {:status 404 :headers {} :body ""}))))

(defn- request [req]
  (let [url (:url req)
        body (fn [] (let [x (:body req)] (if (and (string? x) (pos? (count x))) (json/read-str x) {})))]
    (cond
      (str/starts-with? url "https://store.example/") (store req)
      (str/ends-with? url "/presign")
      (reply 200 {"urls" (into {} (map (fn [k] [k (str "https://store.example/bkt/" k)]) (get (body) "keys")))
                  "ttl" 300})
      :else (broker url (body)))))

(defn- claim
  "the CAS hook: records what it is handed and answers bytes naming the new seal"
  [ctx]
  (swap! seen conj ctx)
  (eb/utf8 (str "claim " (:new-seal ctx))))

(defn- handle
  ([id with-claim?] (handle id with-claim? nil))
  ([id with-claim? stamp]
   (va/at (cond-> {:rung :net :endpoint "https://broker.example" :domain-id "d1" :name id :api-key "k" :root :block
                   :platform {:request request :sleep (fn [_] nil) :now-ms (fn [] 0) :seed 1}}
            with-claim? (assoc :claim claim)
            stamp (assoc :stamp stamp)))))

(def msgs (mapv (fn [i] {:ts i :author (str "a" (mod i 7)) :text (str "message " i)}) (range 600)))

(deftest a-block-root-reads-back-through-a-fresh-handle
  (let [w (handle "b1" true) v {:room "lobby" :msgs msgs}]
    (va/net-reset! w v)
    (let [k (:root-key (get @rows "b1"))]
      (is (and (string? k) (= 96 (count k))) "the root key is a reference: address-hex ‖ seal-hex")
      (is (= v (deref (handle "b1" false)))))))

(deftest the-claim-is-handed-the-graft-and-its-opening
  (let [w (handle "b2" true)]
    (va/net-reset! w {:room "lobby" :msgs msgs})
    (reset! seen [])
    (let [c0 (count @cas)
          stored (count @objects)]
      (va/net-swap! w update :msgs conj {:ts 600 :author "a0" :text "message 600"})
      (let [ctx (last @seen)
            body (last @cas)
            opening (:opening ctx)
            graft (into (set (:branch ctx)) (:retired ctx))]
        (println "MEASURE append opening" (count opening) "blocks; branch" (count (:branch ctx)) "retired"
                 (count (:retired ctx)) "; blocks in the store" stored)
        (is (= (inc c0) (count @cas)))
        (is (= (set (keys opening)) graft) "the opening is the graft's blocks, no more, no fewer")
        (is (some #{(:new-seal ctx)} (:branch ctx)))
        (is (some #{(:old-seal ctx)} (:retired ctx)))
        (is (< (* 10 (count opening)) stored) "the opening is a path, never the tree")
        (is (= (str "claim " (:new-seal ctx)) (eb/utf8->str (eb/from-b64 (get body "aegis"))))
            "the CAS carries the hook's bytes as aegis")
        (is (= 601 (count (:msgs (deref (handle "b2" false))))))))))

(deftest a-block-root-with-no-claim-sends-no-aegis
  (let [w (handle "b3" false)]
    (va/net-reset! w {:a [1 2 3]})
    (is (not (contains? (last @cas) "aegis")))
    (is (= {:a [1 2 3]} (deref (handle "b3" false))))))

(deftest a-stamped-root-carries-its-own-header-in-the-root-blob
  (let [hdr (fn [ctx] (eb/of-ints (map (fn [i] (mod (+ i (:epoch ctx)) 256)) (range route/HEADER))))   ;; eve.bin bytes
        w (handle "b4" true hdr)]
    (va/net-reset! w {:room "lobby" :msgs msgs})
    (let [row (get @rows "b4")
          blob (eb/from-b64 (:root-blob row))]
      (is (= 3 (eb/ubyte blob (dec (eb/bcount blob)))) "the root blob's kind byte names a stamped root")
      (is (= (hdr {:epoch 0}) (route/header-of blob)) "its first 256 bytes are the header the hook answered")
      (is (route/ref-ok? (:root-key row) blob) "the reference's address covers the header, its seal the image")
      (is (= {:room "lobby" :msgs msgs} (deref (handle "b4" false)))))))
