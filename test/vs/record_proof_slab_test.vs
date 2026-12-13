;; vs-test-timeout: 300
(ns record-proof-slab-test
  "the record proof's PEAK, pinned where the peak is: the slab's high-water (vs.core/rt-memory-pages, 64 KB pages; it only
   rises). A compiled program frees only what an atom's write replaces, so the proof's peak is what its slab grew by, and
   check --caps ran the 2 GiB slab out at 22,436 records. Bytes allocated (vs.memstat laps) ranks the groupings the wrong
   way round, so this reads pages. It is a file of its own so its process starts with a fresh high-water. Grouping a
   record's files (image-records) must grow the slab by no more than the old grouping plus 25% a record at 8,000 records (a cost that grows with the records fails here). MEASURED 2026-12-13,
   wasmtime, 4,000 synthetic records x 5 files, fresh process each: the reduce of update the grouping replaced 3.9 KB a
   record, sorting [dir file value] triples 11.5 KB, a reduce of assoc over the directory runs 7.1 KB."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.release :as rel]))

(defn- ents-of [from n]
  (into {} (mapcat (fn [i] (let [d (str "records/fixture.pure/g" i)]
                             [[(str d "/record") (str "vs-record 1\nname fixture.pure/g" i "\nleaf fn 0 \"count\"\n")]
                              [(str d "/deps") "count\nnth\n"]
                              [(str d "/fn.wasm") (str "wasm-" i)]
                              [(str d "/built/vs.macros%2fdefn-core@2dc7e9be7bd0") ""]
                              [(str d "/built/vs.macros%2fexpand-by-name@71043b2e8a94") ""]]))
                   (range from (+ from n)))))

(defn- grown-per-record
  "bytes the slab's high-water rose by, a record, grouping ents"
  [ents n]
  (let [p0 (vs.core/rt-memory-pages)
        r (rel/image-records ents)
        p1 (vs.core/rt-memory-pages)]
    [(quot (* 65536 (- p1 p0)) n) (count r)]))

;; the old reduce-of-update (3.9-4.2 KB a record) plus 25%; the sorted-triples grouping (11.5 KB) and the pair-built maps (7-9 KB) fail it
(def bound-per-record 5250)

(deftest proof-grouping-slab-growth-is-bounded
  (let [ents (ents-of 0 8000)
        [a n] (grown-per-record ents 8000)]
    (println (str "  record-proof grouping slab growth: " a " B/record at 8,000 records"))
    (is (= 8000 n))
    (testing "no more than the bound a record at 8,000 records (a cost that grew with the records would pass 4,000 and fail here)"
      (is (<= a bound-per-record)))))
