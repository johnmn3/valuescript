(ns net-tree-siblings-test
  "U5: a miss fetches its PARENT's unresolved children and nothing another parent names (vs.base.net.tree; atom.broker
   docs/tiered-atom/README.md constraint 6). A value of three vectors of 40 maps, each map holding a string too long to
   ride inline, is written by VS (vs.atom/net-reset!) and read by a fresh handle over a broker and store stand-in: an
   nth into the second vector and a read of its map's fields must fetch no block of the other vectors' maps, a round per
   level. Every count is the store's own: GETs served (each key logged), read presign rounds asked. The MEASURE lines
   are the receipts. MEASURED before (2026-12-09, live mirror v2): the siblings were every key the blocks of one batch
   named, so three channels' message vectors adopted together shared their runs and a click fetched other channels'
   messages."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.base.net.walk :as walk]
            [vs.atom :as va]))

(def ^:private objects (atom {}))
(def ^:private rows (atom {}))
(def ^:private got (atom []))
(def ^:private rounds (atom 0))

(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})

(defn- atom-id [url] (second (re-find #"/atoms/([^/]+)/" url)))

(defn- broker [url body]
  (let [id (atom-id url) row (get @rows id)]
    (cond
      (str/ends-with? url "/deref")
      (reply 200 (cond-> {"root_key" (:root-key row) "epoch" (or (:epoch row) 0) "lease_id" (str "lease-" id) "lease_ttl" 60}
                   (:root-blob row) (assoc "root_blob" (:root-blob row))
                   (:skeleton-blob row) (assoc "skeleton_blob" (:skeleton-blob row))))
      (str/ends-with? url "/cas-root")
      (if (= (get body "old_key") (:root-key row))
        (let [e (inc (or (:epoch row) 0))]
          (swap! rows assoc id {:root-key (get body "new_key") :root-blob (get body "root_blob")
                                :skeleton-blob (get body "skeleton_blob") :epoch e})
          (reply 200 {"status" "ok" "epoch" e}))
        (reply 409 {"status" "conflict" "current_key" (:root-key row) "current_epoch" (:epoch row)}))
      :else (reply 200 {"status" "ok"}))))

(defn- store [req]
  (let [k (last (str/split (first (str/split (:url req) #"\?")) #"/"))]
    (case (or (:method req) "GET")
      "PUT" (do (swap! objects assoc k (:body req)) {:status 200 :headers {} :body ""})
      "HEAD" {:status (if (contains? @objects k) 200 404) :headers {} :body ""}
      (do (swap! got conj k)
          (if-let [o (get @objects k)] {:status 200 :headers {} :body o} {:status 404 :headers {} :body ""})))))

(defn- request [req]
  (let [url (:url req)
        body (fn [] (let [x (:body req)] (if (and (string? x) (pos? (count x))) (json/read-str x) {})))]
    (cond
      (str/starts-with? url "https://store.example/") (store req)
      (str/ends-with? url "/presign")
      (let [b (body)]
        (when (= "read" (get b "mode")) (swap! rounds inc))
        (reply 200 {"urls" (into {} (map (fn [k] [k (str "https://store.example/bkt/" k)]) (get b "keys"))) "ttl" 300}))
      :else (broker url (body)))))

(defn- handle [id]
  (va/at {:rung :net :endpoint "https://broker.example" :domain-id "d1" :name id :api-key "k"
          :platform {:request request :sleep (fn [_] nil) :now-ms (fn [] 0) :seed 1}}))

(defn- counted
  "[(f) keys-GET rounds] — the store's log across f"
  [f]
  (let [g0 (count @got) r0 @rounds v (f)] [v (subvec @got g0) (- @rounds r0)]))

(defn- mk [n] (mapv (fn [i] {:n n :i i :s (apply str "vector " n " map " i " " (repeat 300 "x"))}) (range 40)))
(def v1 (mk 1))
(def v2 (mk 2))
(def v3 (mk 3))
(def value {:a v1 :b v2 :c v3})

(defn- tree-keys "every block key of collection v's tree" [v] (:keys (walk/walk-all v (fn [_] false))))

(defn- depths
  "key → its depth below the root of value's tree (the root 0), from the blocks' own wire images"
  [v]
  (let [w (walk/walk-all v (fn [_] false)) blocks (:blocks w)]
    (loop [front [(:root w)] d 0 acc {}]
      (if (empty? front)
        acc
        (let [acc (reduce (fn [a k] (if (contains? a k) a (assoc a k d))) acc front)
              nxt (vec (distinct (remove (fn [k] (contains? acc k))
                                         (mapcat (fn [k] (if-let [img (get blocks k)] (walk/child-keys img) [])) front))))]
          (recur nxt (inc d) acc))))))

(deftest a-miss-fetches-its-parents-children-only
  (let [t0 (System/currentTimeMillis)
        w (handle "s1")]
    (va/net-reset! w value)
    (println "PROGRESS written:" (count @objects) "blocks in the store," (- (System/currentTimeMillis) t0) "ms")
    ;; the store's log names eve's block ADDRESSES, the tree its SHA keys: what a read took in is read in the SHA key space,
    ;; as the kernel's SHA table holds it (vs.core/rt-block-lookup: a block this slab adopted from the store)
    (let [others (vec (distinct (mapcat tree-keys (concat v1 v3))))
          depth (depths value)
          ;; the levels the read touches: vector 2's root down to map 5's string, the blocks on that path
          skey (some (fn [[k kind]] (when (= kind :value) k)) (:kinds (walk/walk-all (nth v2 5) (fn [_] false))))
          levels (inc (- (get depth skey) (get depth (walk/value-key v2))))
          resident (fn [ks] (set (filter (fn [k] (some? (vs.core/rt-block-lookup k))) ks)))
          _ (println "PROGRESS walked:" (- (System/currentTimeMillis) t0) "ms")
          o0 (resident others)
          a0 (resident (keys depth))
          r (handle "s1")
          [v dk dr] (counted (fn [] (deref r)))
          b0 (:batches (va/block-stats))
          [m mkeys mr] (counted (fn [] (let [m (nth (:b v) 5)] [(:n m) (:i m) (:s m)])))
          batches (- (:batches (va/block-stats)) b0)
          _ (println "PROGRESS read:" (- (System/currentTimeMillis) t0) "ms")
          leaked (vec (remove (fn [k] (contains? o0 k)) (resident others)))
          took (count (remove (fn [k] (contains? a0 k)) (resident (keys depth))))]
      (println "MEASURE deref" (count dk) "GETs" dr "rounds; (nth (:b v) 5) and its fields" (count mkeys) "GETs" mr
               "rounds," batches "batches, over" levels "levels; tree blocks resident after both" took
               "; blocks of vectors 1 and 3's maps taken in" (count leaked) "of" (count others) "(resident before:" (count o0) ")")
      (is (= [2 5 (:s (nth v2 5))] m))
      (is (= [] leaked) "no block of another vector's maps is fetched")
      (is (<= mr levels) "a round per level touched")
      (testing "the leaf's elements' fields came as one family round: a neighbour's string costs nothing"
        (let [[s6 k6 _] (counted (fn [] (:s (nth (:b v) 6))))]
          (println "MEASURE (:s (nth (:b v) 6)) after it" (count k6) "GETs")
          (is (= (:s (nth v2 6)) s6))
          (is (= 0 (count k6))))))))
