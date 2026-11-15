(ns net-walk-test
  "P4 (eve's doc/network-atoms/IMPL-PLAN.md §4.2): the walker's blobs over each corpus value equal the fixture rows
   (vs/test/vs/fixtures/vsv2-blocks.edn — every key, every blob; a refused row refused again), and a swap's delta names
   exactly the new blocks; a tree adopted from its blobs is checked in canonical form before the walker trusts it (MD-2), and
   a subvec — the strict trie since MD-1 — is such a tree."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.net.bytes :as bytes]
            [vs.net.walk :as walk]
            [vs.net.blob-io :as blob-io]
            [vs.net.snapshot :as snap]))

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
