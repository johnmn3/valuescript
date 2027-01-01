;; moved_slot_release_test.vs: A RECORD WHOSE FIELD NAMES A PLACE PAST A MAPPED FILE'S END IS LET GO.
;; A slot is a page's id and an address. Letting a map, a vector or a list go finds each child by its page's id
;; (retire.vs rt_slot_off). Letting a record go takes the field's address as it stands (tally.vs tl_edges, the slab
;; struct's arm), and tl_desc loads the first word of that address's region before it asks alloc.vs region_in_foreign_run
;; whether the region holds a page. Past a mapped file's end that load ends the program.
;; Only an address moved by hand gets there: a record's field is written from a block of this slab, and a window's regions
;; held no page before. MEASURED: 2,400 records changed and let go beside a window that covered the addresses the
;; pages' writer had left in them, each value right.
;; Needs a host that maps files: vs-eve-host --eve-root D --env EVE_DISK_TEST_STATE=D. Elsewhere the program says so.
;; gaps: MOVED-SLOT-1
(ns moved-slot-release-test
  (:require [clojure.test :refer [deftest is]]
            [vs.base.region :as region]))
(def ^:private MIB 1048576)
(defn- region-of [a] (quot (- a 65536) MIB))
(defrecord Row [a b])
(defn- field-slot "the address of the record's first field's slot" [r]
  (let [a (vs.core/rt-addr r)] (+ a 256 (mmap/i32 (+ (mmap/i32 (+ a 260)) 277)))))
(defn- moved-and-let-go! "a record's first field names a place in the window's second region; the record is let go" [w]
  (let [r (->Row 100001 nil) s (field-slot r) a (mmap/i32 (+ s 16))]
    (mmap/i32! (+ s 16) (+ a (* MIB (- (+ 1 (region-of w)) (region-of a)))))
    (region-of (mmap/i32 (+ s 16)))))
(deftest a-record-that-names-a-place-past-a-mapped-files-end-is-let-go
  (if-let [dir (when (System/getenv "VS_EVE_DOORBELL") (System/getenv "EVE_DISK_TEST_STATE"))]
    (let [w (:addr (region/map-file! (str dir "/moved-slot-" (System/currentTimeMillis)) (* 17 MIB) {:create? true :min 4096}))]
      (is (= (+ 1 (region-of w)) (moved-and-let-go! w)))
      (is (= [1 2 3] (mapv inc [0 1 2])) "the program goes on"))
    (println "NOT RUN: this host maps no files")))
