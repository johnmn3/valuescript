(ns net-walk-test
  "P4 (eve's doc/network-atoms/IMPL-PLAN.md §4.2): the walker's blobs over each corpus value equal the fixture rows
   (vs/test/vs/fixtures/vsv2-blocks.edn — every key, every blob; a refused row refused again), and a swap's delta names
   exactly the new blocks; a tree adopted from its blobs is checked in canonical form before the walker trusts it (MD-2), and
   a subvec — the strict trie since MD-1 — is such a tree."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bytes]   ; the binary (U1b: a walk's blobs are binaries)
            [vs.net.blobs :as walk]
            [vs.net.blobs :as blob-io]
            [vs.base.net.snapshot :as snap]
            [vs.aegis.header :as h]))

(def fixture-paths ["test/vs/fixtures/vsv2-blocks.edn" "vs/test/vs/fixtures/vsv2-blocks.edn"])

(defn- read-fixtures []
  (some (fn [p] (try (read-string (slurp p)) (catch Exception _ nil))) fixture-paths))

(defn- row-of [rows name] (some (fn [r] (when (= name (:name r)) r)) rows))

(deftest walk-matches-the-fixtures
  (let [rows (read-fixtures)]
    (is (vector? rows))
    ;; each corpus value rebuilt here from its printed form: content-addressed blocks key alike wherever they are built
    (doseq [row rows]
      (testing (:name row)
        (let [v (read-string (:value row))]
          (if (false? (:portable? row))
            (is (thrown? Exception (walk/walk-all v (fn [_] false))) "the walker refuses it, as the generator recorded")
            (let [w (walk/walk-all v (fn [_] false))]
              (is (= (:root row) (:root w)) "the root key")
              (is (= (:set-root? row) (:set-root? w)))
              (is (= (set (map :sha (:blocks row))) (set (keys (:blocks w)))) "the same blob set")
              (doseq [b (:blocks row)]
                (is (= (:image b) (bytes/hex (or (get (:blocks w) (:sha b)) ""))) (str (:kind b) " " (subs (:sha b) 0 12) " blob"))))))))))

(deftest delta-names-the-new-blocks
  (let [a (walk/walk {:a 1})
        b (walk/walk {:a 1 :b [1 2]})
        d (walk/delta (set (keys (:blocks a))) b)]
    (is (= (:root b) (first (:branch d))))
    (is (= (set (keys (:blocks b))) (set (:branch d))))
    (is (every? (fn [sha] (contains? (:blocks b) sha)) (:new d)))
    (is (not (some (fn [sha] (contains? (:blocks a) sha)) (:new d))) "a new blob is not an old block")
    (is (contains? (set (:retired d)) (:root a)) "the old root is retired")
    (is (= (set (:retired d)) (set (remove (fn [sha] (contains? (:blocks b) sha)) (keys (:blocks a))))))
    (testing "a value's own slot SHA (the snapshot's reference) is the walk's root"
      (is (= (snap/slot-sha (snap/serialize-value {:a 1 :b [1 2]})) (:root b))))))

(deftest upload-dedups
  (let [objs (atom {}) log (atom [])
        store {:presign (fn [mode shas] (into {} (map (fn [s] [s (str "https://s/bkt/" s "?sig")]) shas)))
               :fetch (fn [url init]
                        (let [k (last (clojure.string/split (first (clojure.string/split url #"\?")) #"/"))
                              m (:method init)]
                          (swap! log conj [m k])
                          (cond (= m "HEAD") {:status (if (contains? (deref objs) k) 200 404) :headers {} :body ""}
                                (= m "PUT") (do (swap! objs assoc k (:body init)) {:status 200 :headers {} :body ""})
                                :else {:status 404 :headers {} :body ""})))}
        w (walk/walk {:k {:nested [1 2 3]} :s #{:a}})]
    (is (= (count (:blocks w)) (walk/upload! store w)))
    (is (= (set (keys (:blocks w))) (set (keys (deref objs)))) "every block is in the store under its SHA")
    (is (= (count (:blocks w)) (count (filter (fn [[m _]] (= m "PUT")) (deref log)))))
    (walk/upload! store w)
    (is (= (count (:blocks w)) (count (filter (fn [[m _]] (= m "PUT")) (deref log)))) "a second upload PUTs nothing (HEAD 200)")))

(deftest fetched-trees-are-checked
  (testing "MD-2: a tree adopted from its blobs (the kernel's adopt row checks each block) is canonical whole"
    (doseq [v [{:a 1 :b "x" :c [1 2 3]} (into {} (map (fn [i] [i (str "v" i)]) (range 300))) (vec (range 100))
               #{:a :b :c} {:m {:k [1 {:z 2}]}}]]
      (let [w (walk/walk-all v (fn [_] false))]
        (doseq [[k b] (:blocks w)] (blob-io/load-blob-into-slab nil k b))
        (let [off (vs.core/rt-block-lookup (:root w))]
          (is (number? off) "the root adopted under its key")
          (is (= 0 (vs.core/rt-check-canonical off)) "rt-check-canonical: 0")
          (is (nil? (walk/check-canonical! off (:root w))))
          (is (= (:root w) (:root (walk/walk v))) "walk trusts the adopted tree: its root, nothing banked")))))
  ;; MD-4 (the merged MD-1 + MD-2 tree): MD-1's canonical re-pack builds a subvec as the strict trie, so the row MD-2 wrote
  ;; here — a subvec relaxed, refused by the check and by adopt — went red with the merge (MEASURED: 313 passed, 2 failed,
  ;; "Expected exception but none thrown"): the shape it refused is no longer produced. A relaxed node stays refused, now
  ;; pinned crafted (vs/test/core-census/kernel_merkle_verify.py V3 / V4, CANON_RELAXED).
  (testing "a subvec (vec_slice) is the strict trie since MD-1: canonical whole, adopted, keyed as the conj-built vector"
    (let [s (subvec (vec (range 100)) 50 90)]
      (is (nil? (walk/check-canonical! (vs.core/rt-addr s) "subvec")))
      (let [w (walk/walk-all s (fn [_] false))]
        (doseq [[k b] (:blocks w)] (blob-io/load-blob-into-slab nil k b))
        (is (= 0 (vs.core/rt-check-canonical (vs.core/rt-block-lookup (:root w)))) "adopted, and canonical whole")
        (is (= (:root w) (walk/value-key (vec (range 50 90)))) "its key is the conj-built vector's")))))

;; ── a fixed-layout deftype instance has a digest and no wire form (lane M struct-defect, 2026-11-16) ────────────────
;; MEASURED before (valuescript e62199fce, docs/vs-flat-analysis/spikes/struct-defect/probes/walkprobe.log): an
;; instance's band in its holder's image was 32 zero bytes, which the walk reads as an empty slot —
;; `(walk-all {:k (WkQ. "name-in-a-field" [1 2 3])})` answered 2 blocks, the map root and its node, where a vector in the
;; instance's place answers 7: the instance and everything beneath it left out, without a word. The kernel now seals
;; an instance (eve.vs THE STRUCT SEAL), so the band is its digest and the walk reaches the block: refused by name
;; (refuse-struct!), as a root and beneath a holder. The rows beneath a holder fail on a pair without the kernel
;; change; the root rows pass there too. The holders are maps: a map root is sealed when it is built.
(deftype WkP [^:int32 x ^:int32 y])
(deftype WkQ [a b])

(deftest a-fixed-layout-instance-is-refused-by-name
  (testing "as the root"
    (is (thrown-with-msg? clojure.lang.ExceptionInfo #"fixed-layout deftype instance"
                          (walk/walk-all (WkP. 1 2) (fn [_] false))))
    (is (thrown-with-msg? clojure.lang.ExceptionInfo #"fixed-layout deftype instance" (walk/value-key (WkP. 1 2)))))
  (testing "beneath a holder: never dropped without a word"
    (is (thrown-with-msg? clojure.lang.ExceptionInfo #"fixed-layout deftype instance"
                          (walk/walk-all {:k (WkQ. "name-in-a-field" [1 2 3])} (fn [_] false))))
    (is (thrown-with-msg? clojure.lang.ExceptionInfo #"fixed-layout deftype instance"
                          (walk/walk-all {:p (WkP. 1 2) :s "station"} (fn [_] false))))
    (is (not= (walk/value-key {:k (WkP. 1 2)}) (walk/value-key {:k (WkP. 1 3)})) "a field apart, a holder's key apart")
    (is (= (walk/value-key {:k (WkP. 1 2)}) (walk/value-key {:k (WkP. 1 2)})) "equal fields, one key"))
  (testing "a value holding none walks as before"
    (is (= 7 (count (:blocks (walk/walk-all {:k ["name-in-a-field" [1 2 3]]} (fn [_] false))))))))

;; an ATTESTED record (aegis FORMAT.md §2.6: its digest SHA-256(image ‖ band), the band its own header's bytes 64..191)
;; beneath a holder is banked under its digest with its band — eve.net.route's RECORD blob (kind 4). Before (read at
;; valuescript 67b2217025f, 2026-12-08): walk-block! compared the digest with SHA-256(image) and threw "walk: the image
;; of block … hashes to …, its SHA is …" for every record, so no chat write could cross the network atom's tree.
(deftest an-attested-record-is-banked-with-its-band
  (let [rec (hash-map :id "m1" :author "alice" :text "hello")
        rc (h/attest! rec {:epoch 3 :spec-id (bytes/of-ints (repeat 32 5)) :evaluator (bytes/of-ints (repeat 16 9))
                           :group-root (bytes/of-ints (repeat 32 7)) :principal-commit nil})
        k (bytes/hex (vs.core/rt-block-text-bin (+ (vs.core/rt-addr rec) h/EXTCID_SHA_OFF) h/EXTCID_SHA_SIZE))
        w (walk/walk-all {:messages [rec]} (fn [_] false))
        img (get (:blocks w) k)
        band (get (:bands w) k)]
    (is (= 0 rc) "the record is attested")
    (is (some? img) "the record is banked under its digest")
    (is (= 128 (bytes/len band)) "with its 128-byte band")
    (is (= k (bytes/hex (vs.core/rt-crypto-sha256 (bytes/join [img band])))) "its digest is SHA-256(image ‖ band)")
    (is (not= k (bytes/hex (vs.core/rt-crypto-sha256 img))) "never its image's SHA")
    (is (= [k] (vec (keys (:bands w)))) "only the record carries a band")))
