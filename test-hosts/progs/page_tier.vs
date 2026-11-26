(ns page-tier-prog
  "P8 (eve's doc/network-atoms/IMPL-PLAN.md §4.4) on a real host, on the wire EM6 made eve's: a reader that holds only a
   value's key fetches its blocks BY KEY, verifies each and reads the value back (VSv1's network tier and fetch-on-miss,
   1b37d45e:src/vs/eve/sio.js:713 — on blocks, not L14's pages: SCOPE §4.2). PT_MODE=write builds a 300-entry map,
   encodes it into its blocks (eve.net.codec: each one's wire image under its key, WIRE.md §7) and PUTs them to the
   object-store stand-in at $STORE_PORT by presigned URL from its /presign (vs.net.blob-io; never a /blob/<sha>
   endpoint), then prints `blobs:<n>` and `root:<key>`. PT_MODE=read starts from that key alone
   ($ROOT): the tree fetched level by level (vs.net.blob-io/fetch-tree: one presign call a level, every block checked
   against its key) and decoded (eve.net.codec). $PT_N sets the map's size (default 300). One line per result; the
   driver checks them and the store's request log. (PT_MODE=bound — the working-set bound over block pages the block
   tier adopted, Phase 3 unit 3.2 — went with the block tier: EM6.)"
  (:require [vs.net.coordinator :as coord]
            [vs.net.blob-io :as blob-io]
            [vs.base.net.bytes :as bytes]
            [eve.net.codec :as codec]))

(def store {:presign (coord/presigner {:endpoint (str "http://127.0.0.1:" (System/getenv "STORE_PORT")) :domain-id "store" :api-key ""})})

(defn- want [i] (* 10 i))

(def n (let [s (System/getenv "PT_N")] (if (and s (not= "" s)) (parse-long s) 300)))

(defn- equal? [m] (and (= n (count m)) (every? (fn [i] (= (want i) (get m i))) (range n))))

(cond
  (= "write" (System/getenv "PT_MODE"))
  (let [m (zipmap (range n) (map want (range n)))
        {root :root blocks :blocks} (codec/encode m)]
    (doseq [[k img] blocks] (blob-io/upload-blob nil store k (bytes/of-ints img)))
    (println (str "blobs:" (count blocks)))
    (println (str "root:" root))
    (println "done"))

  :else
  (do
    (try
      (let [root (System/getenv "ROOT")
            have (blob-io/fetch-tree [root] store)]
        (println (str "read:" (if (equal? (codec/decode root false (fn [k] (get have k)))) "equal" "differs"))))
      (catch :default e (println (str "error:" (ex-message e)))))
    (println "done")))
