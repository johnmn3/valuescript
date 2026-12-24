(ns vs.memstat
  "vs.memstat — a running program's memory, bank by bank, read from the kernel's own receipts (program_runtime.vs, the
   rt-kstat rows; vs/docs/architecture.md, Memory). Nothing here allocates in the kernel or changes what it frees: each
   receipt is a block the kernel writes and this namespace reads and releases.

   The banks:
   - the slab: its linear memory in 64 KB pages (rt-memory-pages) and its claimed 1 MB regions (rt-region-ctr, cell 0
     of the header) against the last sound region slot, 2,046 — past it, or when the host refuses to grow the memory,
     `out of memory: no memory left in the slab` (program_runtime.vs slab_full);
   - the sixteen size classes (alloc.vs): per class its live blocks (set bits of its pages' bitmaps), its blocks in
     all (live + free) and the pages it owns — a region's sub-pages (64 KB, 256 KB, then whole 1 MB regions as a class
     graduates) count one each (rt-kstat-classes); class 15, the coalescing overflow for blocks past
     10,240 B, by its descriptor tables (rt-kstat-c15: pages, allocated descriptors and bytes, free ones, the largest
     free extent, the retired extent);
   - the retire machinery (retire.vs): the epoch counters (rt-kstat-epoch: retired, freed, swept, stale, overflow …)
     and the hold ledger (rt-kstat-ledger: entries in use, segments, holds and releases, degraded);
   - this instance's allocator counters (rt-kstat-alloc: regions claimed, pages adopted and released, drains …);
   - THE TALLY's counters and the boot-armed switches with their counters and THE SPIKE's U1_OFF mask
     (rt-kstat-tally: `tally`).
   What these banks should do is eve's model (vs/docs/memory-model.md): a committed write reclaims what it superseded
   by VSv1's exact walk, epoch-gated — the epoch counters show whether it does.

   `lap!` is the per-class flow between two calls: blocks allocated and freed in each class since the last lap (the
   kernel's alloc tracking, rt-alloc-track-start/stop — stopped and re-armed, so laps never overlap). Class 15, which
   the tracking does not count, rides as two more entries: its live bytes grown and shrunk since the last lap, read from
   its census. The first lap
   arms it and answers zeros. A program that laps around its phases sees which phase builds what; one that snapshots
   between events sees which bank grows and which one fills.

   `json` writes a snapshot (maps, vectors, numbers, strings, keywords) as one JSON text, for a host that collects a
   line per event." {:vs/lang true}
  (:require [clojure.string :as str]))

(def class-count 16)
(def last-region-slot 2046)

(defn- words
  "the n i32s at receipt block s from index i, boxed"
  [s i n]
  (loop [k 0 acc []] (if (< k n) (recur (inc k) (conj acc (vs.core/rt-kstat-at s (+ i k)))) acc)))

(defn- receipt
  "the n i32s of the receipt block `(f)` writes, the block released"
  [f n]
  (let [s (f) v (words s 0 n)]
    (vs.core/rt-kstat-free s)
    v))

(def -block-sizes (atom nil))

(defn block-sizes
  "each class's block size in bytes (class 15: 0, its blocks are sized per allocation)"
  []
  (or @-block-sizes
      (reset! -block-sizes (mapv (fn [c] (if (= c 15) 0 (vs.core/rt-class-block-size c))) (range class-count)))))

(defn classes
  "the sixteen classes: {:live [blocks in use] :total [blocks, live and free] :pages [pages owned]}, each indexed by
   class (class 15's live and total are 0 here: its extents are in `c15`); a class's capacity in bytes is its total
   times its block size"
  []
  (let [s (vs.core/rt-kstat-classes)
        r {:live (words s 0 16) :pages (words s 16 16) :total (words s 36 16)}]
    (vs.core/rt-kstat-free s)
    r))

(defn c15
  "class 15's census: [pages allocated allocated-bytes free free-bytes unused bad-status locked tiling-violations
   unmerged-free-pairs largest-free data-size retired retired-bytes]"
  []
  (receipt vs.core/rt-kstat-c15 14))

(defn epoch
  "the retire counters: [list-n retired freed-now swept stale overflow ring-slots sweeps freed-mode2 refused]"
  []
  (receipt vs.core/rt-kstat-epoch 10))

(defn ledger
  "the hold ledger: [used degraded holds releases purged refused slots segments grows waits spins sweep-misses
   hold-timeouts limit queued]"
  []
  (receipt vs.core/rt-kstat-ledger 15))

(defn allocator
  "this instance's allocator counters: [thread-id claimed adopted released drains drained pushes fallback walks
   c15-lock atomic plain]"
  []
  (receipt vs.core/rt-kstat-alloc 12))

(defn tally
  "THE TALLY's receipt and THE SWITCHES (1BRC Unit 1, bench/runs-2026-11-05/b1/PLANS.md; rt-kstat-tally): a map of
   THE TALLY's counters [holds drops zeros taken freed overflow unheld lost-attempt-frees unknown-kinds made-counted
   forgotten flush-rounds 0 queue-entries] (:counters), the modes armed at boot (:flush-mode 0 strict · 1 batched,
   from VS_TALLY_FLUSH; :flush-t, VS_TALLY_FLUSH_T; :eek-mode 0 draw · 1 skip while the keystream is off, from VS_EEK)
   and their counters (:flush-calls advancing flushes, :flush-empty of them freeing nothing, :eek-issue,
   :eek-pool-fill, :eek-ring-busy, :eek-no-key, :eek-skipped; :eek-issue and :eek-skipped count until the run's second
   thread starts, and stop there), and THE SPIKE's mask (:u1-off, from VS_U1_OFF: the Unit 1
   items switched off for the run — lazy 1 · flushgate 2 · handover 4 · logstage 8 · derive 16; 0, every item on, is the
   default). Observation only; not part of `snapshot`, so its output is unchanged"
  []
  (let [v (receipt vs.core/rt-kstat-tally 25)]
    {:counters (subvec v 0 14)
     :flush-mode (nth v 14) :flush-t (nth v 15) :eek-mode (nth v 16)
     :flush-calls (nth v 17) :flush-empty (nth v 18)
     :eek-issue (nth v 19) :eek-pool-fill (nth v 20) :eek-ring-busy (nth v 21) :eek-no-key (nth v 22)
     :eek-skipped (nth v 23) :u1-off (nth v 24)}))

(defn snapshot
  "every bank now: {:pages :regions-claimed :last-region-slot :classes :c15 :epoch :ledger :allocator}"
  []
  {:pages (vs.core/rt-memory-pages)
   :regions-claimed (vs.core/rt-region-ctr)
   :last-region-slot last-region-slot
   :classes (classes)
   :c15 (c15)
   :epoch (epoch)
   :ledger (ledger)
   :allocator (allocator)})

(def -c15-last
  "class 15's live bytes (allocated + retired, from its census) at the last lap; written only while tracking is stopped"
  (atom nil))

(defn- c15-live-bytes []
  (let [c (c15)] (+ (nth c 2) (nth c 13))))

(defn lap!
  "[16 allocs, then 16 frees] per class since the last lap (zeros the first time, which arms the tracking), then class
   15's bytes: [grown shrunk] since the last lap. The kernel's tracking counts blocks of classes 0-14 only (class 15 is
   served by the coalescing pages, sized per allocation), so class 15 is read from its census with tracking stopped:
   its live bytes now against the last lap's — a net change, not separate allocations and frees"
  []
  (let [s (vs.core/rt-alloc-track-stop) v (words s 0 32)
        now (c15-live-bytes) last @-c15-last d (if (nil? last) 0 (- now last))]
    (vs.core/rt-kstat-free s)
    (reset! -c15-last now)
    (vs.core/rt-alloc-track-start)
    (conj v (if (pos? d) d 0) (if (neg? d) (- d) 0))))

(defn lap-bytes
  "a lap's [allocated freed] bytes over all sixteen classes: classes 0-14 by their block counts, class 15 by its
   census's net change (a lap of 32 counts, from before class 15 was carried, reads classes 0-14 only)"
  [lap]
  (let [bs (block-sizes)]
    (loop [c 0 a 0 f 0]
      (if (< c 15)
        (recur (inc c) (+ a (* (nth lap c) (nth bs c))) (+ f (* (nth lap (+ 16 c)) (nth bs c))))
        (if (> (count lap) 33) [(+ a (nth lap 32)) (+ f (nth lap 33))] [a f])))))

(defn add-laps [a b] (if (nil? a) b (mapv + a b)))

(defn- json-str [s]
  (str "\"" (str/replace (str/replace (str s) "\\" "\\\\") "\"" "\\\"") "\""))

(defn json
  "x as one JSON text: maps (keys by name), vectors and seqs, numbers, booleans, nil, strings and keywords"
  [x]
  (cond
    (nil? x) "null"
    (or (true? x) (false? x)) (str x)
    (number? x) (str x)
    (keyword? x) (json-str (name x))
    (string? x) (json-str x)
    (map? x) (str "{" (str/join "," (map (fn [[k v]] (str (json-str (if (keyword? k) (name k) k)) ":" (json v))) x)) "}")
    (or (vector? x) (seq? x)) (str "[" (str/join "," (map json x)) "]")
    :else (json-str x)))
