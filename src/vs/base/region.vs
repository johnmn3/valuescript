(ns vs.base.region
  "vs.base.region (was vs.mmap; the base eve.region's VS adapter, vs.tier and vs.eve-disk are built on — a program names
   vs.region, the facade over eve.region that keeps these names: John's layering, INSPECT-SIMULATOR-PLAN U1 L3) — a file's pages mapped into the program's own linear memory, through the embedder that serves the
   doorbell (vs/hosts/eve-mmap/NOTES.md; vs-eve-host). The program reserves a window in a run of consecutive slab
   regions ((mmap/reserve! n): no allocator ever hands a block out of them, and the allocator's region walks step
   over the run without reading it — alloc.vs FOREIGN_MAGIC), asks the host to map a file over it, and from
   then on reads and writes the file's bytes with the program-runtime mmap arms — plain loads and stores at any
   alignment, and the aligned seq-cst atomics ((mmap/cas-i32! a e d) …) every other process mapping the file uses.

   The doorbell is the program's last wasm page; the host announces it as VS_EVE_DOORBELL in the environment and
   writes 1 at its version word before _start. A request: claim the page (state 0 -> 3 by CAS, so threads take
   turns), write the op and its operands, publish (state 1), wait for the answer (state 2), read it, release
   (state 0). Under a plain `wasmtime run` there is no doorbell: every function here throws, naming the host.

     (map-file! path window-bytes)            the file at the HOST path `path` (absolute, under a --eve-root of the
     (map-file! path window-bytes opts)       host) mapped over a fresh window of `window-bytes`; opts :min (extend
                                              the file to at least this many bytes) :create? — a window
                                              {:addr :len :path :size}; throws with the host's errno
     (extend-file! w size)                    the file grown to at least `size` bytes (never shrunk) — its size
     (file-size w)                            the file's size now
     (unmap! w)                               the window's pages unshared (anonymous zeroes; the regions stay ours)
     (sync! addr len)                         the mapped bytes forced to their file (msync MS_SYNC; the durability spike)
     (flock! addr off len) (funlock! …)       an exclusive OFD fcntl lock on a window's file, held across requests
     (truncate! w size)                       the window's file truncated to size (ftruncate; shrink included)
     (scratch! n)                             a private window of n bytes no file backs (staging memory)
     (slab-file-backed?)                      is the program's own slab per-page files (vs-eve-host --cache-path; L14 C11)
     (claimed-regions)                        this slab's claimed regions (header cell 0; any host)
     (evict! addr len)                        regions [addr, addr+len) out of memory: synced to their page files and
                                              dropped; the next access refaults them at the same address (L14 C9)
     (resident-regions n)                     {:count c :resident #{k …}} — the regions 0..n-1 with a page in memory
     (resident-bitmap n) (resident? rb k)     the same answer as the host's bitmap, no set built
     (resident-scan n f)                      (f count resident? pages data?) over the host's answer in place: nothing
                                              built (a policy's per-run read; L14 unit 7 round 2); data? is a fn of a region
                                              index: more than 32 pages in memory, a page of data past the allocator's
                                              header area (round 3)
     (page-window! n)                         n page slots (1 MiB regions of one reserved run) for map-page! (L14 C12)
     (map-page! addr k)                       the slab directory's page file k mapped over the page slot at addr: the
                                              disk tier past 2 GiB, read page by page through a window (L14 C12)
     (map-value-page! addr k)                 map-page!, PRIVATE: a VALUE window — the program adopts the page through its
                                              CID-to-region table and the kernel's header stamps stay in memory, never
                                              in the file (L14 unit 7, C12 values past 2 GiB; vs.tier/window-tier)
     (tier-counts)                            {:remaps :page-files :rss-file} — the host's disk-tier receipts" {:vs/lang true})

(def ^:private OP_MAP 1)
(def ^:private OP_EXTEND 2)
(def ^:private OP_SIZE 3)
(def ^:private OP_UNMAP 4)
(def ^:private OP_EVICT 6)
(def ^:private OP_RESIDENT 7)
(def ^:private OP_PAGE 8)
(def ^:private OP_TIER 9)
(def ^:private OP_SYNC 10)
(def ^:private OP_FLOCK 11)
(def ^:private OP_FUNLOCK 12)
(def ^:private OP_TRUNC 13)

(def ^:private EAGAIN 11)
(def ^:private EACCES 13)

(def ^:private ENOENT 2)

(def ^:private -doorbell (atom nil))   ; the checked doorbell address, read once: an eviction policy makes thousands of
                                      ; requests, and each re-read and re-parsed the environment (L14 unit 7)

(defn- -doorbell! []
  (let [s (System/getenv "VS_EVE_DOORBELL")]
    (when (nil? s)
      (throw (ex-info "vs.mmap: no embedder serves the doorbell — run the program under vs-eve-host (vs/hosts/eve-mmap)"
                      {})))
    (let [d (parse-long s)]
      (when (not= 1 (mmap/load-i32 (+ d 52)))
        (throw (ex-info "vs.mmap: the doorbell is not served (version word is not 1)" {:doorbell d})))
      d)))

(defn- doorbell []
  (or (deref -doorbell) (reset! -doorbell (-doorbell!))))

(defn- claim! [d]
  (loop []
    (let [w (mmap/cas-i32! d 0 3)]
      (when (not= 0 w)
        (mmap/wait-i32 d w 0.05)
        (recur)))))

(defn- await-answer!
  "spins on the doorbell's state until the host answers (2). The counters stay below 4,096 — the small integers a program
   never allocates (L14 unit 7: a counter past them boxed every spin, and an eviction policy's thousands of requests left
   that garbage in the slab); 51 rounds of 4,000 tries: the same bound as before"
  [d]
  (loop [round 0 tries 0]
    (cond (= 2 (mmap/load-i32 d)) nil
          (< tries 4000) (do (mmap/wait-i32 d 1 0.05) (recur round (inc tries)))
          (> round 50) (throw (ex-info "vs.mmap: the host did not answer the doorbell within 10 s" {:doorbell d}))
          :else (recur (inc round) 0))))

(defn- -path!
  "the request's path written into the claimed doorbell page at d; a throw (a path the page cannot take) releases the page"
  [d path]
  (try (mmap/store-i32! (+ d 48) (mmap/bytes! (+ d 64) path))
       (catch :default e (mmap/store-i32! d 0) (throw e))))

(defn- -answer!
  "(answer d) over the host's answer in the claimed doorbell page at d, the page released on every way out"
  [answer d]
  (try (answer d) (finally (mmap/store-i32! d 0))))

(defn- request!
  "One doorbell round trip, answered as ONE value and no composite: the host's size / count when it answered 0 (-1 for an
   op that answers none), else -65536 - its errno (`failed?`, `errno`); with `answer` (a fn of the doorbell's address, called only when the host answered 0,
   before the page is released) that fn's value instead of the size. MEASURED (L14 unit 7 round 2, the eve-mmap host,
   a scratch probe that did not survive; re-runnable as probes/gp_attrib.vs's `vec2` line): the [result size] vector this answered before was ~2.2 KB of slab per request — a two-element vector —
   and every eviction made one; a compiled program frees only what an atom's write replaces.
   The page is this request's from claim! until it is released (state 0), and a throw out of `answer` releases it (the L14
   unit-7-round-2 audit, N-d: the page stayed claimed and every later request waited in claim! for ever), as does a throw
   while the path is written. The `try` sits in its own fn, entered only by the requests that carry an answer fn or a path:
   MEASURED (C12, 1,025 map-page! requests under the eve-mmap host, RssFile growth): a try around every request doubled it,
   17.6-18.3 MB -> 35.2-35.7 MB of file-backed slab. A host that never answers (await-answer!'s throw) keeps the page: the
   host may still write the answer into it."
  ([op addr flags len min path] (request! op addr flags len min path nil))
  ([op addr flags len min path answer]
  (let [d (doorbell)]
    (claim! d)
    (mmap/store-i32! (+ d 4) op)
    (mmap/store-i32! (+ d 8) addr)
    (mmap/store-i32! (+ d 12) flags)
    (mmap/i64! (+ d 16) len)
    (mmap/i64! (+ d 24) min)
    (if path
      (-path! d path)
      (mmap/store-i32! (+ d 48) 0))
    (mmap/store-i32! d 1)
    (await-answer! d)
    (let [r (mmap/load-i32 (+ d 32))]
      (cond (not= r 0) (do (mmap/store-i32! d 0) (- -65536 r))
            answer (-answer! answer d)
            :else (let [v (mmap/i64 (+ d 40))] (mmap/store-i32! d 0) v))))))

(defn- failed? "is request!'s answer an errno" [x] (and (number? x) (< x -65535)))
(defn- errno "the errno of a failed request!'s answer" [x] (- -65536 x))

(defn- check!
  "x, request!'s answer — or the throw \"vs.mmap: <what><path>: errno <n>\". `path` is any value, turned into text only on
   the throw (an eviction's address was stringified on every request: ~0.2 KB each, measured)"
  [what path x]
  (when (failed? x)
    (throw (ex-info (str "vs.mmap: " what path ": errno " (errno x)) {:errno (errno x) :path path})))
  x)

(def ^:private WASM_PAGE 65536)

(defn- round-up [n] (* WASM_PAGE (quot (+ n (dec WASM_PAGE)) WASM_PAGE)))

(defn reserve!
  "A fresh window of at least n bytes (whole 64 KiB wasm pages, the host's mapping unit) — its address. Throws when
   the slab cannot supply the regions."
  [n]
  (let [a (mmap/reserve! (round-up n))]
    (when (nil? a) (throw (ex-info "vs.mmap: no room for a window" {:bytes n})))
    a))

(defn map-file!
  ([path window-bytes] (map-file! path window-bytes {}))
  ([path window-bytes opts]
   (let [len (round-up window-bytes)
         a (reserve! len)
         rs (request! OP_MAP a (if (:create? opts) 1 0) len (or (:min opts) 0) path)]
     {:addr a :len len :path path :size (check! "cannot map " path rs)})))

(defn try-map-file!
  "map-file!, or nil when the file does not exist (and opts asks no :create?)."
  [path window-bytes opts]
  (let [len (round-up window-bytes)
        a (reserve! len)
        s (request! OP_MAP a (if (:create? opts) 1 0) len (or (:min opts) 0) path)]
    (cond (not (failed? s)) {:addr a :len len :path path :size s}
          (= (errno s) ENOENT) nil
          :else (check! "cannot map " path s))))

(defn extend-file! [w size]
  (when (> size (:len w))
    (throw (ex-info (str "vs.mmap: " (:path w) " must reach " size " B, past its " (:len w) " B window") {:w w})))
  (check! "cannot extend " (:path w) (request! OP_EXTEND (:addr w) 0 size 0 nil)))

(defn file-size [w] (check! "cannot stat " (:path w) (request! OP_SIZE (:addr w) 0 0 0 nil)))

(defn unmap! [w] (check! "cannot unmap " (:path w) (request! OP_UNMAP (:addr w) 0 0 0 nil)) nil)

;; ── durability (eve durability spike, 2026-10-27): force and cross-process file locks ──────────────────────
(defn sync!
  "Force the mapped bytes [addr, addr+len) to their file (the host's msync, MS_SYNC; len 0 forces to the end of
   the window addr stands in). The force eve's B and journal paths reach through eve.mem/ISyncableRegion on the
   VS region — the same call the JVM seat answers with MappedByteBuffer.force and the Node seat with its addon
   msync. nil; throws with the host's errno (ENOENT when addr is in no file window)."
  [addr len]
  (check! "cannot sync " addr (request! OP_SYNC addr 0 len 0 nil))
  nil)

(defn flock!
  "One non-blocking attempt at the exclusive cross-process lock on the file mapped at window addr, over its
   bytes [off, off+len) (len 0: to the end of the file): true when this process holds the lock now, false when
   another process does. The host's mechanism is an OFD fcntl lock (F_OFD_SETLK), measured to mutually exclude
   with the JVM seat's FileChannel.lock in both directions; flock(2) and lock-directory mechanisms do not
   interact with it. The caller spins — the host never blocks its doorbell thread on a lock. Throws with the
   host's errno on any other failure."
  [addr off len]
  (let [r (request! OP_FLOCK addr 0 off len nil)]
    (cond (not (failed? r)) true
          (or (= (errno r) EAGAIN) (= (errno r) EACCES)) false
          :else (check! "cannot lock " addr r))))

(defn funlock!
  "Release this process's flock! on the file mapped at window addr over [off, off+len). Releasing a lock this
   process does not hold is a no-op. nil; throws with the host's errno."
  [addr off len]
  (check! "cannot unlock " addr (request! OP_FUNLOCK addr 0 off len nil))
  nil)

(defn truncate!
  "The file at w truncated (or zero-extended) to size bytes — ftruncate, shrink included: the journal's
   checkpoint/compact. (extend-file! only grows, by the doorbell's design; this is its own op.) The file's new
   size; throws with the host's errno."
  [w size]
  (check! "cannot truncate " (:path w) (request! OP_TRUNC (:addr w) 0 size 0 nil)))

(defn scratch! [n] {:addr (reserve! n) :len (round-up n)})

;; ── the program's own slab (vs-eve-host --cache-path; L14 C9 / C10 / C11) ─────────────────────────────────────────
(defn claimed-regions
  "this slab's claimed regions: REGION_CTR_OFF, header cell 0 (alloc.vs; header-map.vs) — a plain load, any host"
  []
  (mmap/i32 0))

(defn slab-file-backed?
  "is the program's slab per-page files the host maps (vs-eve-host --cache-path: VS_CACHE_PATH is set)"
  []
  (and (some? (System/getenv "VS_EVE_DOORBELL")) (some? (System/getenv "VS_CACHE_PATH"))))

(defn evict!
  "the slab regions [addr, addr + len) out of memory: the host syncs them to their page files and drops them; the next
   access refaults them from the files at the same address, so nothing that points into them moves. nil; throws with the
   host's errno (ENOTSUP 95 when the slab is not file-backed)"
  [addr len]
  (check! "cannot evict " addr (request! OP_EVICT addr 0 len 0 nil))
  nil)

(defn resident-bitmap
  "{:count c :bits [byte …]}: the slab regions 0..n-1 with any page in memory (the host's mincore), as the host answers
   it — bit (k mod 8) of byte (k quot 8). No set is built: a policy that runs every few thousand reads asks this one
   (L14 unit 7, measured: a 1,606-region set rebuilt per run filled a 2 GiB slab in 62 runs)"
  [n]
  (check! "cannot read residency" ""
          (request! OP_RESIDENT 0 0 n 0 nil
                    (fn [d] {:count (mmap/i64 (+ d 40))
                             :bits (let [nb (quot (+ n 7) 8)]
                                     (loop [i 0 t (transient [])]
                                       (if (< i nb) (recur (inc i) (conj! t (mmap/u8 (+ d 64 i)))) (persistent! t))))}))))

(defn resident-scan
  "the host's residency of the slab regions 0..n-1 (mincore), handed to (f count resident? pages data?) while the doorbell
   still holds the answer — count the regions with any page in memory, pages the 4 KiB pages in memory (the working set in
   bytes / 4096: a region count overstates it, a region one page of which an allocator walk read reads resident) —
   `resident?` a fn of a region index reading the host's bitmap in place, so no vector is built per call, and `data?` the
   same over the host's second bitmap: the region has MORE than 32 pages in memory, a page of data past the allocator's
   header area (MEASURED, probes/peak_regions.vs: the allocator's page walk leaves exactly 32 pages resident in a region
   it only read; round 3, M2). (L14 unit 7 round 2, MEASURED on the eve-mmap host: a keyword lookup
   into resident-bitmap's map cost ~290 B of slab per region tested, a 171-element vector ~140 KB; reading the answer page
   in place costs nothing; re-runnable as gp_attrib.vs's `kw` line, the round-2 scratch probe gp_lookup.vs did not survive). f makes no doorbell request (the doorbell is held until it returns) and answers anything but a
   number below -65535; its value is this fn's. Throws with the host's errno"
  [n f]
  (check! "cannot read residency" ""
          (request! OP_RESIDENT 0 0 n 0 nil
                    (fn [d] (f (mmap/i64 (+ d 40))
                               (fn [k] (not= 0 (bit-and (mmap/u8 (+ d 64 (quot k 8))) (bit-shift-left 1 (rem k 8)))))
                               (mmap/i64 (+ d 320))
                               (fn [k] (not= 0 (bit-and (mmap/u8 (+ d 384 (quot k 8))) (bit-shift-left 1 (rem k 8))))))))))

(defn resident?
  "is region k set in a resident-bitmap answer"
  [rb k]
  (not= 0 (bit-and (nth (:bits rb) (quot k 8)) (bit-shift-left 1 (rem k 8)))))

(defn resident-regions
  "{:count c :resident #{k …}}: the slab regions 0..n-1 with any page in memory (the host's mincore)"
  [n]
  (let [rb (resident-bitmap n)]
    {:count (:count rb) :resident (set (filter (fn [k] (resident? rb k)) (range n)))}))

;; ── the disk tier past 2 GiB (vs-eve-host --cache-path; L14 C12, G3) ─────────────────────────────────────────────
;; A 32-bit slab addresses 2,047 regions; the slab directory may hold more page files (page.NNNN.bin past slot 2046).
;; They are read PAGE BY PAGE through a window the host remaps over one file after another; VS_EVE_WINDOW_MB (the knob
;; eve_disk.vs reads for its windows) is the window's size — it bounds the resident bytes, never the total read.
(def ^:private REGION 1048576)

(defn page-window!
  "n page slots for map-page!: the addresses of n consecutive 1 MiB regions of one reserved run (reserve!; the run's
   first region keeps its FOREIGN header, so the slots are the regions after it). n defaults to VS_EVE_WINDOW_MB (64)"
  ([] (page-window! (or (some-> (System/getenv "VS_EVE_WINDOW_MB") parse-long) 64)))
  ([n]
   (let [b (- (reserve! (* (inc n) REGION)) WASM_PAGE)]
     (mapv (fn [i] (+ b (* (inc i) REGION))) (range n)))))

(defn map-page!
  "the slab directory's page file k (page.<k>.bin, 0..65535 — past slot 2046 included) mapped over the page slot at addr
   (a page-window! address): the slot's present bytes are synced to their file first. The remap count of this run;
   throws with the host's errno (ENOENT 2 no such file, ENOTSUP 95 the slab is not file-backed)"
  [addr k]
  (check! "cannot map page file page." k (request! OP_PAGE addr 0 k 0 nil)))

(defn map-value-page!
  "map-page!, mapped PRIVATE (OP_PAGE flags bit 1): page file k over the page slot at addr as a VALUE window (L14 unit 7,
   C12) — the program registers the page in its CID-to-region table, the kernel stamps its header (owner; the eviction
   mark) in memory only, and the file is never written through the mapping; the next remap drops those bytes. The remap
   count; throws with the host's errno"
  [addr k]
  (check! "cannot map page file page." k (request! OP_PAGE addr 2 k 0 nil)))

(defn tier-counts
  "{:remaps n :page-files n :rss-file bytes}: map-page!'s remaps this run, the page files the slab directory holds, and
   the host process's resident file-backed bytes"
  []
  (check! "no disk-tier counts" ""
          (request! OP_TIER 0 0 0 0 nil (fn [d] {:remaps (mmap/i64 (+ d 64)) :page-files (mmap/i64 (+ d 72))
                                                 :rss-file (mmap/i64 (+ d 80))}))))
