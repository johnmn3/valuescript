;; gaps: CHAT-PEER-1B · atom.broker aegis/docs/chat-peer/IMPL-PLAN.md U3 "step 1b"
;; vs-test-timeout: 1200 — the first compile of vs.atom's :net rung pulls eve.net.* and vs.base.net.tree through the prelude
(ns net-graft-skeleton-test
  "Step 1b of atom.broker's chat-peer plan (aegis/docs/chat-peer/IMPL-PLAN.md, U2-REGION-OPENING.md §7-§8): the
   skeletons validated in VSv2, against the network atom (vs.atom's :net rung over eve.net.atom, the kernel's block
   tier) with a broker and store stand-in whose counts are the store's own.

   THE SKELETON is eve's WIRE.md §4 blob: \"SKEL\" · version u32 LE (1) · prior-count u32 LE · branch-count u32 LE ·
   prior SHAs · branch SHAs, at most 128 keys, sent with every cas-root and answered on deref, on a 409 and on a watch
   push. Validated here:
     · the format, byte for byte, of every skeleton a writer sent;
     · every key it names is a block in the store, and EVERY block in the store hashes to its key (SHA-256 of its
       bytes) — the skeleton never names a block the store could not prove;
     · a WINNER's skeleton grafted onto a READER's adopted tree: a reader that had read a path, then lost a race to a
       writer that changed it, takes the winner's skeleton in on its retry (the 409, then the deref's skeleton) and
       then reads the winner's changed path with no GET beyond the skeleton's own — and its own write lands on top;
     · the same graft from a watch push, the blocks adopted exactly the skeleton's missing ones, each one GET.
   The MEASURE lines are the receipts.

   RED, MEASURED 2026-12-08 02:00 AM ET (valuescript unit/app-feat-vs at ca4e78cf86b, VS_ENGINE=wasmtime, wasmtime
   45.0.1; compile 22 min, run 20 min at load ~10): `WALLED(run: form 15 throw #error { :cause "block 7ffd85d2…
   is a block by content this slab does not hold; no block tier serv…`. The first deftest throws a by-content fault
   (program_runtime.vs pm_exc why 5) that vs.base.net.tree's registry does not name. NOT VERIFIED, read from the
   source: note-children! registers only the children not resident when their parent is adopted, and the blocks a
   writer cut in this slab are never registered at all, while a block resident then can be reclaimed later (a
   writer's tally letting go at its CAS: here the winner's write inside the reader's swap, or the reader's own) — a
   later read of it faults, and no tier serves it. Two handles over one slab with a write between their reads is the
   shape; one process per handle (the chat clients) does not reach it."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.crypto :as crypto]
            [vs.net.bytes :as b]
            [vs.atom :as va]))

(def ^:private objects (atom {}))
(def ^:private rows (atom {}))
(def ^:private gets (atom []))
(def ^:private skeletons (atom []))

(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})

(defn- atom-id [url] (second (re-find #"/atoms/([^/]+)/" url)))

(defn- broker
  "deref and cas-root over `rows`: the writer's skeleton kept beside its root, answered on deref and on a 409 (WIRE.md
   §2: a 409 carries the winner's root and its graft)"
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
          (when-let [s (get body "skeleton_blob")] (swap! skeletons conj s))
          (swap! rows assoc id {:root-key (get body "new_key") :root-blob (get body "root_blob")
                                :skeleton-blob (get body "skeleton_blob") :epoch e})
          (reply 200 {"status" "ok" "epoch" e}))
        (reply 409 (cond-> {"status" "conflict" "current_key" (:root-key row) "current_epoch" (:epoch row)}
                     (:skeleton-blob row) (assoc "skeleton_blob" (:skeleton-blob row)))))
      :else (reply 200 {"status" "ok"}))))

(defn- store [req]
  (let [k (last (str/split (first (str/split (:url req) #"\?")) #"/"))]
    (case (or (:method req) "GET")
      "PUT" (do (swap! objects assoc k (:body req)) {:status 200 :headers {} :body ""})
      "HEAD" {:status (if (contains? @objects k) 200 404) :headers {} :body ""}
      (do (swap! gets conj k)
          (if-let [o (get @objects k)] {:status 200 :headers {} :body o} {:status 404 :headers {} :body ""})))))

(defn- request [req]
  (let [url (:url req)
        body (fn [] (let [x (:body req)] (if (and (string? x) (pos? (count x))) (json/read-str x) {})))]
    (cond
      (str/starts-with? url "https://store.example/") (store req)
      (str/ends-with? url "/presign")
      (reply 200 {"urls" (into {} (map (fn [k] [k (str "https://store.example/bkt/" k)]) (get (body) "keys"))) "ttl" 300})
      :else (broker url (body)))))

(defn- handle [id]
  (va/at {:rung :net :endpoint "https://broker.example" :domain-id "d1" :name id :api-key "k"
          :platform {:request request :sleep (fn [_] nil) :now-ms (fn [] 0) :seed 1}}))

(defn- counted "[(f) the keys GET from the store across f]" [f]
  (let [g0 (count @gets) v (f)] [v (subvec @gets g0)]))

(defn- sha-hex [x] (crypto/bytes->hex (crypto/sha256 x)))

(defn- skel-parse
  "a SKEL blob's base64 → {:version :prior [hex] :branch [hex] :size} (WIRE.md §4), or {:bad why}"
  [b64]
  (let [v (vec (b/from-b64 b64)) n (count v)]
    (if (or (< n 16) (not= [83 75 69 76] (subvec v 0 4)))
      {:bad "no SKEL magic"}
      (let [ver (b/read-u32le v 4) pc (b/read-u32le v 8) bc (b/read-u32le v 12)
            shas (fn [from k] (mapv (fn [i] (b/hex (subvec v (+ from (* 32 i)) (+ from (* 32 (inc i)))))) (range k)))]
        (if (not= n (+ 16 (* 32 (+ pc bc))))
          {:bad (str "length " n " is not 16 + 32 × " (+ pc bc))}
          {:version ver :prior (shas 16 pc) :branch (shas (+ 16 (* 32 pc)) bc) :size n})))))

(def users (into {} (map (fn [i] [(str "u" i) {:name (str "user " i) :age i}]) (range 1000))))

(deftest a-winners-skeleton-grafts-onto-a-losers-adopted-tree
  (let [w (handle "g1") r (handle "g1")]
    (va/net-reset! w {:users users})
    (let [v0 (deref r)
          _ (get (:users v0) "u1")                    ; the reader's adopted tree: the path to u1
          runs (atom 0)
          ;; the reader's swap; its first run lets the writer win the race (the writer changes u1's path), so the
          ;; reader's CAS is answered 409 and it retries on the winner's root and skeleton
          f (fn [v] (when (= 1 (swap! runs inc)) (va/net-swap! w assoc-in [:users "u1" :age] 1001))
              (assoc-in v [:users "u2" :age] 2002))
          a0 (:adopted (va/block-stats))
          [v1 swap-gets] (counted (fn [] (va/net-swap! r f)))
          adopted (- (:adopted (va/block-stats)) a0)
          skel (skel-parse (:skeleton-blob (get @rows "g1")))
          [u1 read-gets] (counted (fn [] (get-in v1 [:users "u1"])))]
      (println "MEASURE reader's swap: f ran" @runs "times," (count swap-gets) "GETs," adopted
               "adopted; winner's path read after it:" (count read-gets) "GETs; last skeleton" (count (:branch skel)) "branch keys")
      (is (= 2 @runs) "a 409, then the retry on the winner's root (the graft spares no re-run: NAMED LIMIT, atom.cljc)")
      (is (= {:name "user 1" :age 1001} u1) "the winner's write is under the reader's")
      (is (= {:name "user 2" :age 2002} (get-in v1 [:users "u2"])))
      (is (= 0 (count read-gets)) "the winner's changed path came in with its skeleton: reading it fetches nothing")
      (is (every? (fn [k] (contains? @objects k)) swap-gets) "every GET the retry made is a block in the store")
      (testing "the committed value, read fresh"
        (let [v2 (deref (handle "g1"))]
          (is (= 1001 (get-in v2 [:users "u1" :age])))
          (is (= 2002 (get-in v2 [:users "u2" :age]))))))))

(deftest a-pushed-skeleton-grafts-with-one-get-a-missing-block
  (let [w (handle "g2") r (handle "g2")]
    (va/net-reset! w {:users users})
    (let [v0 (deref r)
          _ (get (:users v0) "u7")
          _ (va/net-swap! w assoc-in [:users "u7" :age] 7007)
          row (get @rows "g2")
          skel (skel-parse (:skeleton-blob row))
          a0 (:adopted (va/block-stats))
          [named push-gets] (counted (fn [] (va/net-on-push! r {"type" "root-changed" "root_key" (:root-key row)
                                                               "epoch" (:epoch row) "skeleton_blob" (:skeleton-blob row)})))
          adopted (- (:adopted (va/block-stats)) a0)
          [v deref-gets] (counted (fn [] (deref r)))
          [u read-gets] (counted (fn [] (get-in v [:users "u7"])))]
      (println "MEASURE push: skeleton" (count (:branch skel)) "keys," (count push-gets) "GETs," adopted
               "adopted; deref" (count deref-gets) "GETs; (get users \"u7\")" (count read-gets) "GETs")
      (is (= (set (map str named)) (set (:branch skel))) "the push took in exactly the keys the skeleton names")
      (is (= (count push-gets) adopted) "each block adopted is one GET")
      (is (= (count push-gets) (count (set push-gets))) "no block fetched twice")
      (is (every? (set (:branch skel)) push-gets) "nothing fetched that the skeleton does not name")
      (is (= 7007 (:age u)))
      (is (= 0 (+ (count deref-gets) (count read-gets))) "after the graft the changed path reads with no GET"))))

(deftest every-skeleton-is-well-formed-and-every-block-hashes-to-its-key
  (let [w (handle "g3")]
    (va/net-reset! w {:users users :log (mapv (fn [i] {:i i}) (range 300))})
    (va/net-swap! w assoc-in [:users "u9" :age] 9)
    (va/net-swap! w update :log conj {:i 300}))
  (testing "the format (WIRE.md §4), for every skeleton any writer in this file sent"
    (is (pos? (count @skeletons)))
    (doseq [s @skeletons]
      (let [p (skel-parse s)]
        (is (nil? (:bad p)) (str (:bad p)))
        (is (= 1 (:version p)))
        (is (<= (+ (count (:prior p)) (count (:branch p))) 128) "at most 128 keys")
        (is (= (count (:branch p)) (count (set (:branch p)))) "no key named twice")
        (is (every? (fn [k] (contains? @objects k)) (:branch p)) "every key names a block in the store"))))
  (testing "every block in the store hashes to its key"
    (let [bad (remove (fn [[k o]] (= k (sha-hex o))) @objects)]
      (println "MEASURE store" (count @objects) "blocks," (count bad) "whose SHA-256 is not their key")
      (is (pos? (count @objects)))
      (is (empty? bad) (str (count bad) " blocks do not hash to their keys, e.g. " (first (map first bad)))))))
