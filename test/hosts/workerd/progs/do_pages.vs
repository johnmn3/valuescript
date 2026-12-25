(ns do-pages
  "L14 C17 (G5): a Durable Object's pages live in its SQLite storage (VSv1's SQLite page pool and Durable Object tier).
   One program in two roles (VS_HOST): the entry Worker forwards to the object \"pages\"; the object answers
     GET /write  a 10,000-entry map built and saved — every page of the slab and the map's slot into the object's SQLite
                 (vs.tier sql-store, save!): `wrote <pages>`
     GET /read   after the object restarted on the same storage: the map read back through the sql tier, each page
                 faulted in once: `read:equal adoptions:<n>` (or `read:differs` / `read:none`)
     GET /store-put, /store-get  the page store alone (no slab pages): one text under one key into the object's SQLite
                 through the sql store's :put, read back through its :get after a restart: `put` / `got:<text>`
     GET /bound  the plan's 64-page working-set bound (vs.base.net.pages/working-set!, :memory mode — a Durable Object's wasm memory
                 never gives a page back, so the bound is LOGICAL: past it the oldest adopted pages are written back to the
                 object's SQLite and their regions reused by the next adoptions, L14 unit 7): the map read back under it,
                 `bounded resident:<r> claimed:+<c>` when the adopted pages resident stay <= 64 and the regions the read
                 claimed <= 64 + 4, else `unbounded …`; then two reads under a 4-page bound, ` evict:<n> reloads:<n>
                 reuses:<n> equal:<bool>` appended. The observable is claimed regions and the CID table's adopted pages
                 (vs.base.net.pages/kstat-tier, the plan's rt-kstat-tier), not memory bytes.
     (GET /net-bound — Phase 3 unit 3.2's network value read through the block tier under a working-set bound — went
     with the block tier: a network value is fetched and decoded whole, vs.net.remote-atom over eve.net.codec.)"
  (:require [vs.http-server :as server]
            [vs.host :as host]
            [vs.region :as mmap]
            [vs.base.net.pages :as tier]))

(defn- want [i] (* 3 i))

(defn- read-equal?
  "the map `save!` left in the object's SQLite, read back whole, unpinned (a held value reads its own bytes with no program
   pin: ruling 2026-10-13, master plan §8): equal?"
  []
  (let [m (tier/restore (tier/sql-store))]
    (boolean (and m (every? (fn [i] (= (want i) (get m i))) (range 10000))))))

(defn- read-across
  "M4 (the unit-7 audit): the map read a hundred keys at a time, each hundred re-reading the root from its text
   (vs.base.net.pages/root-value), the policy run between hundreds — evicted regions reused DURING the read, no program pin:
   ` across:<equal> across-reuses:<n> across-evictions:<n> across-resident:<r>`"
  []
  (let [store (tier/sql-store)
        t ((:get store) "root")
        k0 (tier/kstat-tier)
        ok (loop [i 0 ok true]
             (if (>= i 10000)
               ok
               (let [ok2 (let [m (tier/root-value t)]
                           (boolean (and m (every? (fn [j] (= (want j) (get m j))) (range i (+ i 100))))))]
                 (tier/run-policy!)
                 (recur (+ i 100) (and ok ok2)))))
        k1 (tier/kstat-tier)]
    (str " across:" ok " across-reuses:" (- (:reuses k1) (:reuses k0)) " across-evictions:" (- (:evictions k1) (:evictions k0))
         " across-resident:" (:resident k1))))

(defn- bound-report []
  (let [c0 (mmap/claimed-regions)
        _ (tier/working-set! (* 64 1048576))
        ok (read-equal?)
        _ (tier/run-policy!)
        k (tier/kstat-tier)
        grew (- (:claimed k) c0)
        _ (tier/working-set! (* 4 1048576))
        ok1 (read-equal?)
        _ (tier/run-policy!)
        ok2 (read-equal?)
        _ (tier/run-policy!)
        k2 (tier/kstat-tier)]
    (str (if (and ok (<= (:resident k) 64) (<= grew (+ 64 4))) "bounded" "unbounded")
         " resident:" (:resident k) " claimed:+" grew " pages:" (:entries k) " evictions64:" (:evictions k)
         " evict:" (:evictions k2) " reloads:" (:reloads k2) " reuses:" (:reuses k2) " resident4:" (:resident k2)
         " equal:" (and ok ok1 ok2)
         (read-across))))
(defn- text [s] {:status 200 :headers {"content-type" "text/plain"} :body s})

(defn do-handler [req]
  (let [uri (:uri req)]
    (cond
      (= "/write" uri)
      (text (str "wrote " (tier/save! (tier/sql-store) (zipmap (range 10000) (map want (range 10000))))))
      (= "/read" uri)
      (let [m (tier/restore (tier/sql-store))]
        (text (cond (nil? m) "read:none"
                    (every? (fn [i] (= (want i) (get m i))) (range 10000)) (str "read:equal adoptions:" (:adoptions (tier/stats)))
                    :else "read:differs")))
      (= "/store-put" uri)
      (do ((:put (tier/sql-store)) "probe" "hello-sqlite") (text "put"))
      (= "/store-get" uri)
      (text (str "got:" ((:get (tier/sql-store)) "probe")))
      (= "/bound" uri)
      (text (try (bound-report) (catch :default e (str "unbounded:" (ex-message e)))))
      :else {:status 404 :headers {} :body "?"})))

(defn forward [req]
  (let [r (host/do-fetch "PROGRAM_DO" "pages" (:href req) {:method "GET" :headers {} :body nil})]
    {:status (:status r) :headers (:headers r) :body (:body r)}))

(if (= "cloudflare-do" (host/host-name))
  (server/serve do-handler)
  (server/serve forward))
