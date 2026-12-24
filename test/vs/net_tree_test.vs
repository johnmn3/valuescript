(ns net-tree-test
  "U7-U9: a network atom's collections read through the kernel's own collections (vs.base.net.tree), every block
   faulted in by its key at the kernel's slot resolve (program_runtime.vs pm_serve's block tier) and fetched straight
   from the store with its unresolved siblings, up to 32 a round. The writer is VS (vs.atom/net-reset!: eve.net.atom's
   CAS, the blocks cut by the kernel's walk); every reader is a fresh handle over a broker and store stand-in, and every
   count is the store's own: GETs served, read presign rounds asked. The MEASURE lines are the receipts."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.base.bin :as bytes]
            [vs.base.net.walk :as walk]
            [vs.atom :as va]))

(def ^:private objects (atom {}))
(def ^:private rows (atom {}))
(def ^:private gets (atom 0))
(def ^:private rounds (atom 0))

(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})

(defn- atom-id [url] (second (re-find #"/atoms/([^/]+)/" url)))

(defn- broker
  "deref and cas-root over `rows`, the writer's skeleton kept beside its root (WIRE.md §4)"
  [url body]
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
      (do (swap! gets inc)
          (if-let [o (get @objects k)] {:status 200 :headers {} :body o} {:status 404 :headers {} :body ""})))))

(defn- request [req]
  (let [url (:url req)
        ;; a broker body is JSON; a store PUT's is the block's bytes, never parsed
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
  "[(f) GETs presign-rounds] — the store's counts across f"
  [f]
  (let [g0 @gets r0 @rounds v (f)] [v (- @gets g0) (- @rounds r0)]))

(def users (into {} (map (fn [i] [(str "u" i) {:name (str "user " i) :age i}]) (range 1000))))
(def msgs (mapv (fn [i] {:ts i :author (str "a" (mod i 7)) :text (str "message " i)}) (range 1000)))

(deftest a-reader-faults-in-only-the-blocks-it-reads
  (let [w (handle "t1")]
    (va/net-reset! w {:users users})
    (let [stored (count @objects)
          r (handle "t1")
          [v dg dr] (counted (fn [] (deref r)))
          [u ug ur] (counted (fn [] (get (:users v) "u500")))]
      (println "MEASURE users deref" dg "GETs" dr "rounds; (get users \"u500\")" ug "GETs" ur "rounds; blocks in the store" stored)
      (is (= {:name "user 500" :age 500} u))
      (is (< (+ dg ug) (quot stored 4)) "a point read reads a path, never the tree")
      (testing "a block read once is never fetched again"
        (let [[u2 g2 _] (counted (fn [] (get (:users v) "u500")))]
          (is (= u u2))
          (is (= 0 g2)))))))

(deftest a-vector-is-read-a-run-of-32-at-a-time
  (let [w (handle "t2")]
    (va/net-reset! w {:msgs msgs})
    (let [r (handle "t2")
          [v dg dr] (counted (fn [] (deref r)))
          [n ng nr] (counted (fn [] (reduce (fn [acc i] (+ acc (:ts (nth (:msgs v) i)))) 0 (range 1000))))]
      (println "MEASURE msgs deref" dg "GETs" dr "rounds; nth 0..999" ng "GETs" nr "rounds")
      (is (= 499500 n))
      (is (= (nth msgs 777) (nth (:msgs v) 777)))
      (is (<= nr 160) "the elements' blocks come a run of 32 per round (about n/32 per level)"))))

(deftest the-push-carries-the-skeleton-and-the-peer-hydrates-from-it
  (let [w (handle "t3")]
    (va/net-reset! w {:users users})
    (let [r (handle "t3")
          v0 (deref r)
          _ (get (:users v0) "u1")
          _ (va/net-swap! w assoc-in [:users "u1" :age] 1001)
          ls (va/net-last-swap w)
          row (get @rows "t3")
          push {"type" "root-changed" "root_key" (:root-key row) "epoch" (:epoch row) "skeleton_blob" (:skeleton-blob row)}
          a0 (:adopted (va/block-stats))
          [skel pg _] (counted (fn [] (va/net-on-push! r push)))
          hydrated (- (:adopted (va/block-stats)) a0)
          [v dg _] (counted (fn [] (deref r)))
          [u ug _] (counted (fn [] (get (:users v) "u1")))]
      (println "MEASURE swap imaged" (count (:blobs ls)) "blocks, branch" (count (:branch ls)) "retired" (count (:retired ls))
               "reclaimed" (count (:reclaimed ls)))
      (println "MEASURE push skeleton" (count skel) "keys," hydrated "adopted," pg "GETs; then deref" dg "GETs; (get users \"u1\")" ug "GETs")
      (is (<= (count (:blobs ls)) 12) "a one-entry change images its changed path, never the tree")
      (is (= (count (:branch ls)) (count (:retired ls))) "the path replaced, block for block")
      (is (pos? (count skel)) "the writer's CAS named a skeleton; the push carries it")
      ;; MEASURED (2026-12-24, wasmtime): a changed number or 200-character string adopts one block more than it GETs, a
      ;; 300- or 5,000-character string none: eve.net.route carries a value of at most INLINE-MAX (256) bytes in its
      ;; parent's blob (kind 5)
      (is (= (inc pg) hydrated) "every block the push adopts is one GET, but the changed age: it came in its parent's blob")
      (is (= 1001 (:age u)))
      (is (= 0 (+ dg ug)) "the changed path was taken in from the push: the read after it fetches nothing"))))

(deftest a-written-tree-is-the-kernel-walk
  (testing "the root the CAS names is the kernel's own key for the value"
    (let [w (handle "t4") v {:a {:b [1 2 3]}}]
      (va/net-reset! w v)
      (let [r (handle "t4") got (deref r)]
        (is (= v got))
        (is (= (walk/value-key {:b [1 2 3]}) (walk/value-key (:a got))))))))
