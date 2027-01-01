(ns vs.base.net.pages
  "vs.base.net.pages (was vs.tier; the base — its facade is vs.net.pages, eve.net.pages's names beside this base's: a program names the facade: John's layering, INSPECT-SIMULATOR-PLAN U1 L8) — vs.tier — the page tier of a program's slab (L14 C6 / C18; VSv1's network tier and fetch-on-miss, the 'invariant D' of
   the eve memory model, 1b37d45e:src/vs/eve/sio.js:713). A stored child reference names its child by the CID of the page
   it was written in and its offset there (kernel eve.vs, L14 C5); a page this slab does not hold is a PAGE FAULT the read row
   catches (program_runtime.vs pm_serve): it asks the installed tier for the page by its CID, adopts the bytes into a
   region of its own (the kernel's CID-to-region table) and retries the read. A fault no tier serves is
   java.lang.IllegalStateException naming the CID.

   A TIER is a function of one argument, the page's CID as 32 lowercase hex digits, answering the page's bytes as base64
   text, or nil when it has no such page. `install!` makes one the slab's (the fn lives in an atom here and in the
   slab-header cell the read rows consult, PR_PAGE_TIER_OFF). `store-tier` is built here, over a map {cid text} the
   program holds (pages exported earlier in the same program); `page-store-tier` over a page store (`sql-store`,
   `browser-store`). The exporter's half: `page-ids` (the CIDs of this slab's pages), `page-text` (one page as base64
   text) and `root-text` / `root-value` (a value's reference as text, and back). These are the LOCAL stores — VSv1's
   local pools (SCOPE §4.2); the network has no tier (below).

   THE BLOCK TIER. The slab has one tier fn (vs.core/rt-page-tier!), and this namespace installs it: a page fault asks
   it with the page CID's 32 hex digits (`install!`'s f), a reference by content the kernel's SHA table does not hold
   with the block key's 64 (program_runtime.vs pm_serve's block tier; `block-tier!`'s f — a network atom's,
   vs.base.net.tree, which fetches the block with its unresolved siblings from the store and adopts each). Neither
   installer replaces the other. With no block tier, such a reference reads as the fault's IllegalStateException.

   THE WORKING SET (L14 C9 / C10 / C16 / C17; VSv1's heapCapacity, 1b37d45e:src/vs/eve/tier_defaults.js). `working-set!`
   bounds the regions in memory to `bytes` (default VS_HEAP_CAPACITY); its policy (this namespace's, run by the read rows
   one entry in 4,096 — program_runtime.vs pm_tick — or at once by `run-policy!`) has two modes:
     :file    under vs-eve-host --cache-path the program's own slab is per-page files mapped at their addresses (C11;
              VSv1's cachePath): the policy asks the host which regions are resident and evicts the oldest-claimed ones
              past the bound — the host syncs them to their files and drops them (dirty pages are flushed: the files are
              the truth); the next access refaults a region at the same address, so no pointer moves (`reloads`, VSv1's
              promotions). Residency is all the host reports (mincore); a hot region evicted costs a reload, never a
              wrong read. THE BOUND is on the DATA regions in memory after a policy run, not on any instant and not on all
              the slab's resident pages: a run leaves at most `bound` regions' data pages resident, but the allocator's
              page walk keeps 32 pages of EVERY claimed region's header resident (measured, probes/peak_regions.vs), so
              what is in memory after a run is up to bound x 256 + 32 x claimed pages (:peak-end) — at 1,000,000 elements,
              1,922 claimed regions: 77,888 pages = 304 MiB allowed, 75,451 = 295 MiB measured, against a 64 MiB bound
              (4.75x; header-only evictions outnumber data evictions 27:1, 204,315 : 7,404 — alloc.vs's residual, handed
              to L02 in the work doc §6). Between runs one kernel
              operation touches what it touches — `persistent!` of a vector transient is ONE row (rt-accvec: the builder's
              n items conj'd into a fresh kernel vector). Under the read-row hook the policy ticks inside it (each conj is a
              guarded row: accvec_tick.py, 5 runs over 20,000 items); driven by explicit calls it cannot, and the run after it
              starts with the build in memory (measured, probes/peak_trace.vs: 14,825 -> 123,017 pages at 300,000 elements). :peak-pages is the most pages in memory when a run began.
     :memory  everywhere else — a browser page, a Durable Object, a plain wasmtime run, where a wasm memory never gives a
              page back: the bound is LOGICAL. The pages this slab ADOPTED through a tier past the bound are evicted
              oldest-registered first — each written back to the store `restore` read through (skipped when the installed
              tier is that store's own :get: the store already holds every page adopted through it), then released (kernel
              eve_region_release: its header marked evicted, its region onto alloc.vs's free list) — and the kernel's
              next adoption claims that region again instead of a new one, once no pinned reader can see it (retire.vs's
              epoch gate). A value reached again whose page was evicted faults and the tier reloads the page. Total memory
              stays near the bound plus the program's own working set (the coordinator's ruling of 2026-10-13).
     HELD VALUES (2026-10-13 late evening ET; master plan §8 and L04's MF1 ruling): a value a form
              holds — a let binding, an argument in flight, a temporary — is the form's own data in the runtime atom
              and always reads its own bytes. The bound governs RESIDENCY (whether a held value's page stays in memory),
              never what a held value reads; a program never pins to hold a value, and pinning is never a correctness
              requirement (`pinned` below only delays region reuse). The one known violation in the current build is
              MF1 (L04): a value held across sibling rows of a form can read another page's bytes after its page is
              evicted and its region reused — a conformance bug (shared state changed outside any swap) fixed at the
              producer in L04; vs/test-xfail/persistence-tiers/cross_row.py and retirement-epochs/kernel_direct.py mf1
              are its conformance tests.
   `tier-stats` answers the policy's counts; `kstat-tier` the kernel's (the plan's rt-kstat-tier).

   THE PLATFORM STORES (C17, C16; VSv1's SQLite page pool and Durable Object tier, OPFS L3 and IndexedDB tiers): a
   Durable Object keeps its pages in its SQLite storage (`sql-store!` / `sql-tier`: one table `vs_pages(cid TEXT PRIMARY
   KEY, text TEXT)`), the browser page in OPFS files `page.<cid>` or, where OPFS is absent, an IndexedDB store `vs_pages`
   (`browser-store!` / `browser-tier`). `save!` writes this slab's pages and a root's slot to a store; `restore` reads
   the root back through the store's tier — a restarted object or a reloaded page reads its value as it left it, each
   page faulted in once; under a working-set bound (:memory mode) a page past the bound is written back to the same
   store and its region reused.

   THE DISK TIER PAST 2 GiB (C12). vs.mmap's page-window! / map-page! read a slab directory's page files page by page
   through a remapped window; `window-tier` serves VALUES from them: a fault for a page the index places in a page file
   (past slot 2046 included) maps that file PRIVATE over a window slot and answers the slot (pm_serve registers it); a
   slot is remapped only once no pinned reader can see the page it held (rt-region-evict!, then rt-region-reusable?)." {:vs/lang true}
  (:require [System :as System] [vs.host :as host]
            [vs.base.region :as mmap]
            [vs.base.bin :as bytes]   ; the binary (U1b: was vs.base.net.bytes, byte strings)
            [vs.base.crypto :as crypto]))

;; ── the installed tier ──────────────────────────────────────────────────────────────────────────────────────────
(def -tier (atom nil))

(def -block (atom nil))

(defn- serve
  "the slab's tier fn: a block's key (64 hex digits) to the block tier, a page's CID (32) to the page tier"
  [hex]
  (if (= 64 (count hex))
    (when-let [b (deref -block)] (b hex))
    (when-let [t (deref -tier)] (t hex))))

(defn- arm! [] (vs.core/rt-page-tier! (when (or (deref -tier) (deref -block)) serve)) nil)

(defn install!
  "makes f (a fn of the page CID's 32 hex digits -> base64 text or nil) the slab's page tier; nil removes it. nil"
  [f]
  (reset! -tier f)
  (arm!))

(defn block-tier!
  "makes f (a fn of a block key's 64 hex digits that adopts the block, vs.core/rt-block-adopt!; its answer is not read)
   the slab's block tier; nil removes it. nil"
  [f]
  (reset! -block f)
  (arm!))

(defn installed "the installed tier fn, or nil" [] (deref -tier))

;; ── receipts ─────────────────────────────────────────────────────────────────────────────────────────────────────
(defn stats
  "the page table's receipts: {:entries pages adopted into the table · :adoptions by a tier · :faults thrown · :hits
   reads the table resolved · :regions this slab's claimed regions}"
  []
  (let [s (vs.core/rt-kstat-pages)
        w (fn [i] (vs.core/rt-kstat-at s i))
        r {:entries (w 0) :adoptions (w 1) :faults (w 2) :hits (w 3) :regions (w 5)}]
    (vs.core/rt-kstat-free s)
    r))

;; ── the exporter's half ──────────────────────────────────────────────────────────────────────────────────────────
(def page-bytes 1048576)
(def -chunk 61440)   ; a multiple of 3: each chunk's base64 text concatenates with the next

(defn page-ids
  "the CIDs (32 hex digits) of the pages this slab holds, in region order"
  []
  (vec (keep (fn [k] (vs.core/rt-page-cid-at k)) (range (:regions (stats))))))

;; ── a page's extent: the prefix of its region a reader needs (ExtCID v3 Phase B) ──────────────────────────
;; A page is exported to the end of its last allocated block, the prefix eve's page writer sends (eve.net.pages): every
;; sub-page header, bitmap and descriptor table before it rides along, the free tail does not. The adopter decodes the
;; text into a region it claims (kernel eve_page_adopt_b64: the magic and the CID checked) and reads no byte past the
;; prefix: an adopted page is never allocated from, freed into or retired (alloc.vs region_foreign_p), and a block's
;; reads stay inside the block. Measured before (B2, HEADER-RESTORE-STATUS 2026-10-24 10:46 AM ET): a 4-key-map
;; program's 31 pages exported as whole regions, 43,341,224 B of base64. Every fact read here is the allocator's
;; answer, no layout number of this file's: an offset's page row (rt-kstat-page, alloc.vs alloc_page_info: [page owner
;; class page_size total used …], sub-page aware), a page's data offset (rt-kstat-page-hdr word 4), and the end of a
;; (sub-)page's last allocated or retired block (rt-kstat-page-extent, kernel alloc_kstat_page_extent: a bitmap class's
;; highest set bit, class 15's ALLOCATED / RETIRED descriptors; K3, B0's build of 2026-10-24).

(defn- -page-row [off]
  (let [s (vs.core/rt-kstat-page off)
        r (mapv (fn [i] (vs.core/rt-kstat-at s i)) (range 6))]
    (vs.core/rt-kstat-free s)
    r))

(defn- -data-off [page]
  (let [s (vs.core/rt-kstat-page-hdr page) d (vs.core/rt-kstat-at s 4)]
    (vs.core/rt-kstat-free s)
    d))

(defn page-extent
  "the bytes of the region at base a reader needs: through the end of its last allocated or retired block, over every
   sub-page, as the allocator answers it for every class (rt-kstat-page-extent); the whole region where no allocator
   page is"
  [base]
  (let [[page _ _ ps] (-page-row base)]
    (if (or (zero? page) (<= ps 0))
      page-bytes
      (reduce (fn [ext j]
                (let [p (first (-page-row (+ base (* j ps))))
                      e (if (zero? p) -1 (vs.core/rt-kstat-page-extent p))]
                  (if (neg? e) ext (max ext (+ (- p base) e)))))
              (-data-off page)
              (range (quot page-bytes ps))))))

(defn- -base-of "the base of this slab's region carrying the page cid (its own or an adopted one), or nil" [cid]
  (some (fn [k] (when (= cid (vs.core/rt-page-cid-at k)) (+ 65536 (* k page-bytes)))) (range (:regions (stats)))))

(defn page-text
  "the page whose CID is cid (32 hex digits) as base64 text — its region through the end of its last allocated block
   (page-extent) — or nil when this slab holds no such page"
  [cid]
  (let [b (-base-of cid)
        ext (if b (page-extent b) page-bytes)]
    (loop [off 0 acc []]
      (if (>= off ext)
        (when (seq acc) (apply str acc))
        (let [t (vs.core/rt-page-text cid off (min -chunk (- ext off)))]
          (if (nil? t)
            (when (seq acc) (apply str acc))
            (recur (+ off -chunk) (conj acc t))))))))


(defn root-text
  "v's reference — its page CID, offset and image — as base64 text: an address another slab resolves through its
   own table, faulting the pages in"
  [v]
  (vs.core/rt-slot-text v))

(defn root-value
  "the value root-text's reference names, read through this slab's table (and its tier, on a fault); nil for text that
   is not one reference"
  [text]
  (vs.core/rt-slot-value text))

;; ── the page writer: a value's new blocks as fresh page images (ExtCID v3 Phase B; B0's ruling of
;; 2026-10-24 5:27 PM ET) ──────────────────────────────────────────────────────────────────────────────────────────────
;; The VS twin of eve.net.pages/write-pages. page-text exports a page as its region holds it, and a program's new blocks
;; share their pages with its heap (run 7: client.wasm posted ~10 MB a write, 9-10 pages near a whole region each, where
;; eve's writer posts 8-15 KB). write-pages walks the value from its root, through every slot, never entering a block
;; whose page the receiver holds (held?, a page CID's 32 hex digits — vs.merkle/block-pages' predicate), and places
;; each block it enters, its bytes as this slab holds them (vs.core/rt-block-text-bin), in a fresh page image of its own
;; class: [64-byte header][bitmap][descriptor columns][blocks], the prefix a reader adopts (eve_page_adopt_b64), exactly
;; the layout eve.net.pages writes. Only addressing moves: a headed block's INNER_OFFSET becomes its place in its new
;; page, and a slot that names a block written here takes that block's new page CID and offset; a slot that names a held
;; page is kept as it is. The SHA, the attested band, the root's stamp and every slot's image are the bytes the kernel
;; sealed, so no digest moves (FORMAT.md invariant E; K7 enforces it in the kernel). A block's bytes past its payload
;; are not copied (zero in the image), the vector root's owner stamp is written 0 (unclaimed), as eve writes them.
;; Header and slot fields come from the kernel's rt-extcid-* rows (invariant A); a block's class and size from the
;; allocator (rt-kstat-page, rt-class-block-size). A block of the coalescing class (15) is refused by name, as eve's
;; writer refuses a block past its largest class; so is a list or a relaxed vector node (vs.merkle/block-pages' rule).

(def ^:private -own (vs.core/rt-extcid-own))
(def ^:private -core (vs.core/rt-extcid-core))
(def ^:private -inner (vs.core/rt-extcid-inner-off))
(def ^:private -vbyte (vs.core/rt-extcid-version-off))
(def ^:private -flags (vs.core/rt-extcid-flags-off))
(def ^:private -sha (vs.core/rt-extcid-sha-off))

;; the page image's layout: alloc.vs's page header (PHV2: magic, PAGE_CID, class, block size, region size, total blocks,
;; header size, data offset, owner, version), bm_bytes_for, tally.vs desc_bytes_for — eve.net.pages' numbers
(def ^:private -page-magic 1346455365)       ;; 'PAGE'
(def ^:private -page-hdr 64)                 ;; PAGE_HDR_SIZE
(def ^:private -page-version 5)              ;; PAGE_HEADER_VERSION: the descriptor columns between the bitmap and the blocks
(def ^:private -desc-size 20)                ;; DESC_COL_BYTES_BM: the five 4-byte descriptor columns per block
(def ^:private -adopted-owner 2147483646)    ;; eve.vs PT_ADOPTED_OWNER: the receiver's to read
(def ^:private -bitmap-classes 14)           ;; size_to_class 0..14; 15 is the coalescing class
(def ^:private -root-min {:map-root 336 :vec-root 408})   ;; hamt.vs ROOT_META_OFF + 4, vec.vs VEC_META_OFF + 4
(def ^:private -vec-owner 269)               ;; vec.vs VEC_PAD_OFF (the root pad, 0: no owner stamp since Act 5 Phase 1), 4 bytes

(def ^:private -kind-of-cid
  {"9999999999999999cccccccccccccccc" :map-root "ddddddddddddddddeeeeeeeeeeeeeeee" :node
   "55555555555555556666666666666666" :vec-root "77777777777777778888888888888888" :vec-node
   "11111111111111112222222222222222" :list "33333333333333334444444444444444" :list})
(def ^:private -str-cid "329d9c9b9a999897aaaaaaaaaaaaaaaa")
(def ^:private -text-heads #{"666c776b" "666c6863"})   ;; a keyword's, a char's: [head][count @16][text @24]

(defn- -refuse [msg data] (throw (ex-info (str "vs.tier/write-pages: " msg) data)))
(defn- -u32 [s o] (bytes/read-u32le s o))
(defn- -u48 [s o] (+ (-u32 s o) (* 4294967296 (+ (bytes/at s (+ o 4)) (* 256 (bytes/at s (+ o 5)))))))
(defn- -le48 [n] (bytes/join [(bytes/u32le (mod n 4294967296)) (bytes/u8 (quot n 4294967296)) (bytes/u8 (quot n 1099511627776))]))
;; U1b: the page writer's bytes are binaries (vs.base.bin): joined once (bytes/join), a run of one byte by doubling.
;; A cut of a binary copies the whole of it (the core has no binary sub-range row), so a block's image and a page's
;; base64 take ONE string view of their binary (rt-bin-str) and cut that in place (rt-ssub)
(defn- -fill "n bytes of the value x" [n x]
  (loop [n n piece (binary x) acc (binary)]
    (if (<= n 0) acc (recur (quot n 2) (bytes/join [piece piece]) (if (odd? n) (bytes/join [acc piece]) acc)))))
(def ^:private -B64-SLICE 61440)   ;; bytes: a multiple of 3, so the slices' texts concatenate to the whole's
(defn- -b64 "the base64 text of the binary b, the kernel's encoder over 61,440-byte slices of one string view" [b]
  (let [n (bytes/len b)]
    (if (<= n -B64-SLICE)
      (bytes/to-b64 b)
      (let [view (vs.core/rt-bin-str b)]
        (apply str (mapv (fn [a] (vs.core/rt-b64-encode (vs.core/rt-ssub view a (min n (+ a -B64-SLICE)))))
                         (range 0 n -B64-SLICE)))))))
(defn- -popcount [x] (loop [x x c 0] (if (zero? x) c (recur (bit-and x (dec x)) (inc c)))))
(defn- -zeros "n zero bytes" [n] (-fill n 0))
(defn- -patch
  "the first n bytes of the binary b with each [off piece] of patches (disjoint) written over them: one string view of b
   cut between the patches (rt-ssub) and joined once"
  [b n patches]
  (let [view (vs.core/rt-bin-str b)]
    (loop [ps (sort-by first patches) at 0 acc (transient [])]
      (if (empty? ps)
        (bytes/join (persistent! (if (< at n) (conj! acc (vs.core/rt-ssub view at n)) acc)))
        (let [[o piece] (first ps)]
          (recur (rest ps) (+ o (bytes/len piece))
                 (conj! (if (< at o) (conj! acc (vs.core/rt-ssub view at o)) acc) piece)))))))

(defn- -kv-walk
  "[the value slots, the end] of the n kv entries of a HAMT node's bytes b from p: [key length][value length][key][value]
   — a value of one slot's length is a slot"
  [b p n]
  (loop [i 0 p p out []]
    (if (>= i n)
      [out p]
      (let [kl (-u32 b p) vl (-u32 b (+ p 4 kl)) v (+ p 8 kl)]
        (recur (inc i) (+ v vl) (if (= vl -core) (conj out v) out))))))

(defn- -layout
  "{:kind :slots [offsets in the block] :extent bytes} of the block bytes b (bs its allocation): the slots and the payload
   by the kernel's layouts (hamt.vs, vec.vs: what eve.net.pages and vs.merkle read)"
  [b bs off]
  (let [kind (get -kind-of-cid (bytes/hex-at b 0 16))
        o -own]
    (cond
      (nil? kind)
      (let [h (bytes/hex-at b 0 16)]
        ;; a fixed-layout deftype instance — a kernel struct block (sstruct.vs): CID word 0, its own offset @INNER_OFFSET
        ;; and the tag 0x1A where its body starts — is refused by name. Its shape word (@+260) and its layout word (@+8)
        ;; are this slab's addresses of the shape record and the layout keyword, which no page carries and no reader
        ;; rebases, and its reference fields are slots this walk does not know. MEASURED before (valuescript e62199fce,
        ;; docs/vs-flat-analysis/spikes/struct-defect): the block was laid out as a value with no slot — written whole,
        ;; its fields' blocks never written (3 blocks for {:r (Q. "…" [11 22 33])} where the vector in its place wrote
        ;; 10, the string's bytes in no page), and read by another slab through addresses that are not its own.
        (when (and (>= bs (+ o 8)) (zero? (-u32 b 0)) (= off (-u32 b -inner)) (= 26 (bytes/at b o)))
          (-refuse "a fixed-layout deftype instance is not written (its shape and layout are this slab's addresses)" {:off off}))
        {:kind :value :slots []
         :extent (if (or (= h -str-cid) (contains? -text-heads (subs h 0 8))) (min bs (+ 24 (-u32 b 16))) bs)})
      (= kind :list) (-refuse "a list is not written (vs.merkle/block-pages' rule)" {:off off})
      (= kind :map-root) {:kind kind :slots [(+ o 5)] :extent (max (+ o 69) (get -root-min kind))}
      (= kind :vec-root) {:kind kind :slots [(+ o 17) (+ o 17 -core)] :extent (max (+ o 145) (get -root-min kind))}
      (= kind :vec-node)
      (do (when (= 1 (bit-and (-u32 b (+ o 1)) 1)) (-refuse "a relaxed vector node is not written" {:off off}))
          (let [cap (if (< bs (+ o 9 -core)) 32 (min 32 (quot (- bs o 9) -core)))
                occ (loop [n cap]
                      (let [at (+ o 9 (* -core (dec n)) -vbyte)]
                        (if (and (pos? n) (or (>= at bs) (zero? (bytes/at b at)))) (recur (dec n)) n)))]
            {:kind kind :slots (mapv (fn [i] (+ o 9 (* -core i))) (range occ)) :extent (+ o 9 (* -core occ))}))
      (= 3 (bytes/at b o))   ;; a collision node: its count @1, its entries from @37
      (let [[vs end] (-kv-walk b (+ o 37) (bytes/at b (+ o 1)))] {:kind :coll :slots vs :extent end})
      :else
      (let [dbm (-u32 b (+ o 5)) nbm (-u32 b (+ o 9)) cc (-popcount nbm) dc (-popcount dbm)
            kv (+ o 13 (* -core cc) (* 16 dc))
            [vs _] (-kv-walk b kv dc)]
        {:kind kind :slots (into (mapv (fn [i] (+ o 13 (* -core i))) (range cc)) vs)
         :extent (+ kv (bytes/at b (+ o 3)) (* 256 (bytes/at b (+ o 4))))}))))

(defn- -bm-bytes [n] (* 16 (quot (+ (quot (+ n 7) 8) 15) 16)))
(defn- -desc-bytes [n] (* 16 (quot (+ (* n -desc-size) 15) 16)))
(defn- -data-off-for [n] (+ -page-hdr (-bm-bytes n) (-desc-bytes n)))
(defn- -page-cap
  "the most blocks of bs bytes a page holds after its header, bitmap and descriptors. The walk down starts at the bound
   the unrounded sizes give, 8·(page − header) / (8·(bs + desc) + 1) — every larger n fails before rounding — not at
   page / bs: from there a 32-byte class walked ~15,000 candidates a write (MEASURED 2026-10-26: 5.3 ms of a chat post's
   client). The answer is the same"
  [bs]
  (loop [n (min (quot page-bytes bs) (quot (* 8 (- page-bytes -page-hdr)) (+ (* 8 (+ bs -desc-size)) 1)))]
    (if (<= (+ (-data-off-for n) (* n bs)) page-bytes) n (recur (dec n)))))

(defn- -page-cid
  "a written page's CID: SHA-256(salt ‖ seq u32 ‖ 0 u32 ‖ class)[0..16], byte 0 the class (alloc.vs next_page_cid; eve's)"
  [salt sq cls]
  (let [d (crypto/sha256 (bytes/join [(bytes/bin salt) (bytes/u32le sq) (-zeros 4) (bytes/u8 cls)]))]
    (bytes/join [(bytes/u8 cls) (bytes/slice d 1 16)])))

(defn- -bitmap [n]
  (bytes/join [(-fill (quot n 8) 255)
               (if (pos? (mod n 8)) (bytes/u8 (dec (bit-shift-left 1 (mod n 8)))) (binary))
               (-zeros (- (-bm-bytes n) (quot n 8) (if (pos? (mod n 8)) 1 0)))]))

(defn- -local-of
  "the offset in this slab of the block the 64-B core at slab offset at names: its page CID's region here (this slab's
   own or an adopted one) plus the in-region offset — the page table's rebase; nil for a page this slab does not hold"
  [bases at]
  (let [c (vs.core/rt-block-text-bin at -core)
        base (get bases (bytes/hex-at c 0 16))]
    (when base (+ base (mod (- (-u48 c -inner) 65536) page-bytes)))))

(defn- -bases "{page CID (32 hex) its region's slab offset}, every page this slab holds now" []
  (into {} (keep (fn [k] (let [c (vs.core/rt-page-cid-at k)] (when c [c (+ 65536 (* k page-bytes))])))
                 (range (:regions (stats))))))

(defn- -loaded-child
  "the slab offset of the child of the deferred slot at offset p of the block at off, its page not in this slab: the
   block's own image is asked for, which needs the child's and so loads the page through the tier (a page no tier has
   is the fault's IllegalStateException), and the pages held are read again into the atom bases. A path copy carries
   the slot of a neighbour nothing has read, and a page written before slots left with their images has it blank"
  [bases off p]
  (vs.core/rt-block-image-bin off)
  (reset! bases (-bases))
  (-local-of @bases (+ off p)))

(defn- -deferred-slot
  "the patches that finish the DEFERRED slot at offset p of a block being written, its child the block at slab offset c:
   the child's image, computed now (vs.core/rt-child-image, the bytes slot_store writes eagerly), and its seal-equality
   bits. The kernel seals a collection at its first crossing and never writes the digest back into a slot that names it
   (eve.vs THE PENDING COLLECTION SEAL), so a slot may still hold 32 zero bytes and FLAGS of ACTIVE alone. A kernel that
   adopts the page images such a slot from the child; any other reader folds the zeros and refuses the block
   (eve.net.pages/read-pages: a block's digest is not the SHA its header carries). A page is a crossing, so a slot leaves
   with both. The bits are eve.vs _seq_tier1_bits's; where that needs a kind this walk does not hold (a flat value),
   IDENT: an equal seal then decides nothing and = reads the entries"
  [p c]
  (let [k (vs.core/rt-child-image c)
        img (vs.core/rt-block-text-bin (+ (vs.core/rt-addr k) -sha) 32)
        _ (vs.core/rt-kstat-free k)
        h (vs.core/rt-block-text-bin c -core)
        kind (when (= c (-u48 h -inner)) (get -kind-of-cid (bytes/hex-at h 0 16)))
        own (bit-and (-u32 h -flags) 960)                ;; EXTCID_F_SEQ_ALL
        bits (cond
               (or (= kind :node) (= kind :vec-node)) own
               (= kind :vec-root) (bit-or own 512)        ;; XREP
               (= kind :map-root) (let [m (vs.core/rt-block-text-bin (+ c 324) 12)]   ;; ROOT_FLAGS_OFF 325, ROOT_META_OFF 332
                                    (if (and (<= (bytes/at m 1) 1) (zero? (-u32 m 8))) own (bit-or own 128)))
               :else (bit-or own 128))]                   ;; IDENT
    [[(+ p -flags) (bytes/u32le (bit-or 1 bits))] [(+ p -sha) img]]))

(defn write-pages
  "the pages that carry v's blocks the receiver does not hold — {:root text :pages {cid text} :blocks n :bytes m}:
   :root the base64 of v's 64-byte reference naming its written place (as root-text's, the image and flags kept),
   :pages each written page's CID (32 hex) → its image as base64 text, :blocks the blocks written, :bytes the images'
   size. held? answers true for a page CID (32 hex) the receiver holds (a set of them serves); salt is 32 bytes, the
   written pages' CIDs (fresh per write: a receiver keys its pages by CID). A v whose root block is held is written as
   nothing: {:root (root-text v) :pages {}}"
  [v held? salt]
  (let [held? (if (set? held?) (fn [c] (contains? held? c)) held?)
        rcore (bytes/from-b64 (vs.core/rt-slot-text v))   ;; first: it seals v, and the seal may load pages
        bases (atom (-bases))
        rcid (bytes/hex-at rcore 0 16)]
    (if (or (bytes/zero-at? rcore 0 16) (held? rcid))
      {:root (root-text v) :pages {} :blocks 0 :bytes 0}
      ;; the walk: every block not in a held page, once — {off {:b bytes :bs :cls :kind :slots :extent :kids {slot child}}}
      (let [blocks
            (loop [stack [(vs.core/rt-addr v)] out {}]
              (if (empty? stack)
                out
                (let [off (peek stack) stack (pop stack)]
                  (if (contains? out off)
                    (recur stack out)
                    (let [[page _ cls _] (-page-row off)
                          _ (when (zero? page) (-refuse "a block outside every allocator page" {:off off}))
                          _ (when (> cls -bitmap-classes)
                              (-refuse "a block of the coalescing class (15) is past the page writer's classes" {:off off}))
                          bs (vs.core/rt-class-block-size cls)
                          b (vs.core/rt-block-text-bin off bs)
                          lay (-layout b bs off)
                          kids (reduce (fn [m p]
                                         (let [at (+ off p)]
                                           ;; a slot naming no page (an empty one, a scalar inline) or a held page
                                           ;; is kept; a deferred slot's zero image still names its child's page
                                           (if (or (bytes/zero-at? b p 16) (held? (bytes/hex-at b p 16)))
                                             m
                                             (let [c (-local-of @bases at)]
                                               (when (nil? c)
                                                 (-refuse "a slot names a page this slab does not hold"
                                                          {:off off :slot p :cid (bytes/hex-at b p 16)}))
                                               (assoc m p c)))))
                                       {} (:slots lay))]
                      (recur (into stack (vals kids)) (assoc out off (assoc lay :b b :bs bs :cls cls :kids kids))))))))
            ;; the places: by class, page-cap blocks a page, from region 16 of the writer's address space (eve's)
            by-cls (group-by (fn [off] (:cls (get blocks off))) (sort (keys blocks)))
            pages (vec (mapcat (fn [cls] (map (fn [offs] {:cls cls :bs (vs.core/rt-class-block-size cls) :offs (vec offs)})
                                              (partition-all (-page-cap (vs.core/rt-class-block-size cls)) (get by-cls cls))))
                               (sort (keys by-cls))))
            pages (vec (map-indexed (fn [j p] (assoc p :cid (-page-cid salt (inc j) (:cls p))
                                                      :base (+ 65536 (* page-bytes (+ 16 j)))
                                                      :d0 (-data-off-for (count (:offs p)))))
                                    pages))
            place (into {} (mapcat (fn [p] (map-indexed (fn [i off] [off [(:cid p) (+ (:base p) (:d0 p) (* i (:bs p)))]])
                                                        (:offs p)))
                                   pages))
            image (fn [off]
                    (let [{:keys [b bs kind extent kids slots]} (get blocks off)
                          [_ at] (get place off)
                          n (min bs extent)
                          ps (if (= kind :value) [] [[-inner (-le48 at)]])
                          ps (if (= kind :vec-root) (conj ps [-vec-owner (-zeros 4)]) ps)
                          ps (reduce (fn [ps [p c]]
                                       (let [[ccid cat] (get place c)] (conj ps [p ccid] [(+ p -inner) (-le48 cat)])))
                                     ps kids)
                          ;; a deferred slot leaves with its image, one naming a held page too (a path copy's)
                          ps (reduce (fn [ps p]
                                       (if (or (bytes/zero-at? b p 16) (not (bytes/zero-at? b (+ p -sha) 32)))
                                         ps
                                         (let [c (or (get kids p) (-local-of @bases (+ off p)) (-loaded-child bases off p))]
                                           (when (nil? c)
                                             (-refuse "a slot names a page this slab does not hold"
                                                      {:off off :slot p :cid (bytes/hex-at b p 16)}))
                                           (into ps (-deferred-slot p c)))))
                                     ps slots)]
                      (bytes/join [(-patch b n ps) (-zeros (- bs n))])))
            texts (mapv (fn [p]
                          (let [n (count (:offs p))
                                hdr (bytes/join [(bytes/u32le -page-magic) (:cid p) (bytes/u32le (:cls p)) (bytes/u32le (:bs p))
                                                 (bytes/u32le page-bytes) (bytes/u32le n) (bytes/u32le -page-hdr)
                                                 (bytes/u32le (:d0 p)) (bytes/u32le -adopted-owner) (bytes/u32le -page-version)
                                                 (-zeros 12)])
                                img (bytes/join (into [hdr (-bitmap n) (-zeros (-desc-bytes n))] (mapv image (:offs p))))]
                            [(bytes/hex (:cid p)) img]))
                        pages)
            [ccid cat] (get place (vs.core/rt-addr v))]
        {:root (-b64 (-patch rcore (bytes/len rcore) [[0 ccid] [-inner (-le48 cat)]]))
         :pages (into {} (map (fn [[c img]] [c (-b64 img)]) texts))
         :blocks (count blocks)
         :bytes (reduce + 0 (map (fn [[_ img]] (bytes/len img)) texts))}))))

;; ── tiers ────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn store-tier
  "a tier over m, a map {cid text}: the page text when m holds it, else nil"
  [m]
  (fn [cid] (get m cid)))

;; ── the working set (C9 / C10, and the bound of C16 / C17) ─────────────────────────────────────────────────────────
(def region-bytes 1048576)
(defn- -region [k] (+ 65536 (* k region-bytes)))
;; this slab's claimed regions (vs.mmap/claimed-regions: header cell 0, a plain load): the :file policy needs no page
;; receipts row
(defn- -claimed [] (mmap/claimed-regions))
(def -ws (atom nil))      ; {:mode :file|:memory :bound regions :evicted [12-bit chunk …] :evicted-now n :evictions n :reloads n :runs n}
(def -store (atom nil))   ; the page store `restore` read through: the :memory policy writes a victim back to it
(def -windows (atom []))  ; the state atoms of this program's window tiers (C12): run-policy! recycles their slots
(declare -window-recycle!)

(defn kstat-tier
  "the plan's rt-kstat-tier receipts (vs.core/rt-kstat-tier, kernel eve_region_stats): {:resident adopted pages in memory
   :evictions :reloads :registrations :free regions on the free list :reuses claims the free list served :claimed this
   slab's regions :entries the CID table's entries :held regions held now (every thread: a value a form binds, an atom or
   var stores, an unwound binding the unit has not ended) :holds-taken :holds-released (L04 MF1)}"
  []
  (let [s (vs.core/rt-kstat-tier)
        w (fn [i] (vs.core/rt-kstat-at s i))
        r {:resident (w 0) :evictions (w 1) :reloads (w 2) :registrations (w 3) :free (w 4) :reuses (w 6)
           :claimed (w 8) :entries (w 9) :held (w 10) :holds-taken (w 11) :holds-released (w 12)}]
    (vs.core/rt-kstat-free s)
    r))

(defn- -evict-run!
  "the rl consecutive regions from region rs out of memory in ONE host request (vs.mmap/evict! over their span)"
  [rs rl]
  (when (pos? rl) (mmap/evict! (-region rs) (* rl region-bytes))))

(defn- -file-scan
  "the :file policy's one pass over regions 0..n-1 (resident? / data? read the host's answers in place,
   vs.mmap/resident-scan): [evicted' reloads dgone now runs hgone] — evicted' the new 12-bit chunks (bit set: a region
   whose DATA this policy evicted and that holds no data since), reloads the regions it evicted whose data is back (more
   than the allocator's 32 header pages in memory again: a header read by the allocator's page walk is not a reload),
   dgone the DATA regions evicted by this run (victims with more than 32 pages in memory), hgone the header-only
   regions it evicted too (an allocator walk had made them resident: they count toward the bound and are dropped, but they
   are not working-set evictions), now the regions marked, runs the victims' consecutive runs, each one int: start * 2048 +
   length. The victims are the resident regions past the bound found first scanning up from region 0 (the oldest
   claimed). Builds the chunk vector and the runs vector, nothing per region"
  [n excess ev resident? data?]
  (let [ne (count ev)]
    (loop [k 0 acc 0 bit 1 out (transient []) back 0 gone 0 dgone 0 rs 0 rl 0 now 0 runs (transient [])]
      (if (>= k n)
        [(persistent! (if (= bit 1) out (conj! out acc))) back dgone now (persistent! (if (pos? rl) (conj! runs (+ (* rs 2048) rl)) runs))
         (- gone dgone)]
        (let [res (resident? k)
              dat (data? k)
              was (and (< (quot k 12) ne) (not= 0 (bit-and (nth ev (quot k 12)) bit)))
              victim (and res (< gone excess))
              dvictim (and victim dat)
              marked (or dvictim (and was (not dat)))
              acc (if marked (bit-or acc bit) acc)
              ends (and (not victim) (pos? rl))
              last? (= 11 (rem k 12))]
          (recur (inc k)
                 (if last? 0 acc)
                 (if last? 1 (* 2 bit))
                 (if last? (conj! out acc) out)
                 (if (and dat was) (inc back) back)
                 (if victim (inc gone) gone)
                 (if dvictim (inc dgone) dgone)
                 (if (and victim (zero? rl)) k rs)
                 (if victim (inc rl) 0)
                 (if marked (inc now) now)
                 (if ends (conj! runs (+ (* rs 2048) rl)) runs)))))))

(defn- -file-policy
  "one :file run: one host residency answer read in place (-file-scan), then each run of consecutive victims evicted in
   ONE host request (the host syncs them to their page files and drops them; the next access refaults them at the same
   address: a reload, VSv1's promotion), then a second residency answer for the pages left in memory (the run's END).
   The regions evicted and not seen holding data since are a bitmap of 12-bit chunks — a vector of ints below 4,096, which
   a program never boxes — rebuilt once per run. :evictions and :reloads count DATA regions (more than 32 pages in memory:
   a page of data past the allocator's header area), :header-evictions the header-only regions evicted with them
   (round 3, the round-2 audit's M2: 207,625 evictions over 187 runs were nearly every claimed region per run, the
   allocator's page walk making each resident through its header). :peak-pages is the most 4 KiB pages in memory when a
   run began, :peak-end the most when one ended. MEASURED (L14 unit 7 round 2, the eve-mmap host,
   probes/gp_attrib.vs over d50c9ae's policy: 300,000 elements, 38 runs, 10,207 evictions, the slab regions each piece
   claimed): the persistent evicted SET kept before (edited as a transient every run) left ~14 KB of slab per eviction,
   the victims vector ~1.1 KB, the reload count's filter ~1.4 KB, the doorbell request ~3.3 KB — a compiled program
   frees only what an atom's write replaces"
  []
  (let [st (deref -ws)
        n (-claimed)
        bound (:bound st)
        ev (:evicted st)
        r (mmap/resident-scan n (fn [c resident? pages data?] (conj (-file-scan n (- c bound) ev resident? data?) pages)))
        runs (nth r 4)]
    (loop [i 0]
      (when (< i (count runs))
        (let [x (nth runs i)] (-evict-run! (quot x 2048) (rem x 2048)))
        (recur (inc i))))
    (let [end (mmap/resident-scan (-claimed) (fn [_ _ pages _] pages))]
      (swap! -ws (fn [w] (-> w
                             (assoc :evicted (nth r 0) :evicted-now (nth r 3))
                             (update :reloads + (nth r 1))
                             (update :evictions + (nth r 2))
                             (update :header-evictions (fnil + 0) (nth r 5))
                             (update :runs inc)
                             (update :peak-pages (fnil max 0) (nth r 6))
                             (update :peak-end (fnil max 0) end)))))
    nil))

(defn- -from-store?
  "were the adopted pages read through the store the policy writes back to: the installed tier IS that store's :get (what
   `restore` installs), so every page this slab adopted is already in the store"
  []
  (let [store (deref -store)]
    (and store (identical? (deref -tier) (:get store)))))

(defn- -block-page-cid?
  "is cid (32 hex digits) a BLOCK PAGE's — the kernel's region of blocks adopted from the wire (eve.vs BLOCK PAGES, the
   CID 'BLKP' ‖ region slot ‖ generation ‖ 'BLKP'): no page store holds one, so the :memory policy evicts it without a
   write-back (each block comes back by its key, eve's doc/network-atoms/reports/phase-3.md item 6)"
  [cid]
  (and (= "424c4b50" (subs cid 0 8)) (= "424c4b50" (subs cid 24 32))))

(defn- -memory-policy
  "one :memory run: past the bound, the oldest-registered adopted pages are released — evicted, their regions reused by
   the kernel's next adoptions once no pinned reader can see them. Before its release a page is written back to the store
   `restore` read through UNLESS the installed tier is that store's :get (-from-store?: every page this slab adopted
   came through it, so the store already holds it; pages are immutable under their CID). The candidates are read IN PLACE
   from the kernel's snapshot (vs.core/rt-kstat-adopted: pairs [region base, registration sequence], the oldest has the
   lowest sequence) and the snapshot is freed on every exit, a throwing write-back (:put) included: no vector per page,
   no sort, and no write-back text for a page the store already holds — MEASURED (L14 unit 7 round 3, the round-2 audit's
   N-J; probes/gp_attrib.vs): the [base seq] vector per adopted page cost ~2.2 KB of slab each run, and `page-text`'s
   `(apply str …)` of the 17 base64 chunks a ~1.4 MB string (two regions) per eviction — a compiled program frees only
   what an atom's write replaces, so a cycle claimed more regions than it freed. Cost: each release scans the snapshot
   for the next-oldest live page, O(n x excess) per run for n adopted pages (n is at most the slab's 2,047 regions;
   excess is what the bound overshoots since the last run). Runs only on a builder carrying the rt-kstat-adopted row
   (the round-3 branch's gen-1): the C16 / C17 drivers' 4-page legs and eve_mmap_tiers.py c12v are its legs"
  []
  (let [st (deref -ws)
        ws (deref -windows)
        windowed (when (seq ws) (set (mapcat (fn [w] (:all (deref w))) ws)))   ; a window tier's slots are its own to recycle
        s (vs.core/rt-kstat-adopted)
        released
        (try
          (let [n (vs.core/rt-kstat-at s 1)
                live? (fn [i] (not (contains? windowed (vs.core/rt-kstat-at s (+ 2 (* 2 i))))))
                nlive (loop [i 0 c 0] (if (< i n) (recur (inc i) (if (live? i) (inc c) c)) c))
                excess (- nlive (:bound st))
                store (when (not (-from-store?)) (deref -store))]
            (loop [done 0 floor -1]
              (if (>= done excess)
                done
                ;; the live page with the lowest sequence above the last one released
                (let [i (loop [i 0 best -1]
                          (if (< i n)
                            (recur (inc i)
                                   (if (and (live? i) (> (vs.core/rt-kstat-at s (+ 3 (* 2 i))) floor)
                                            (or (neg? best)
                                                (< (vs.core/rt-kstat-at s (+ 3 (* 2 i))) (vs.core/rt-kstat-at s (+ 3 (* 2 best))))))
                                     i
                                     best))
                            best))]
                  (if (neg? i)
                    done
                    (let [b (vs.core/rt-kstat-at s (+ 2 (* 2 i)))]
                      (when (:put store)
                        (let [cid (vs.core/rt-page-cid-at (quot (- b 65536) region-bytes))]
                          (when (and cid (not (-block-page-cid? cid))) ((:put store) cid (page-text cid)))))
                      (recur (if (vs.core/rt-region-release! b) (inc done) done)
                             (vs.core/rt-kstat-at s (+ 3 (* 2 i))))))))))
          (finally (vs.core/rt-kstat-free s)))]
    (swap! -ws (fn [w] (-> w (update :evictions + released) (update :runs inc))))
    nil))

(defn run-policy!
  "one run of the working-set policy now (once working-set! installed it: at every unit's end that leaves no unit open on
   any thread — vs.core/rt-unit-end, a server's request — and, in a program that opens no unit, from the read rows one
   entry in 4,096; never while a unit is open, never inside a fault's serve): the bound's evictions, and each window
   tier's slots recycled (half its slots kept free or pending, at least 2). nil"
  []
  (when-let [st (deref -ws)]
    (if (= :file (:mode st)) (-file-policy) (-memory-policy)))
  (doseq [w (deref -windows)] (-window-recycle! w (max 2 (quot (:n (deref w)) 2))))
  nil)

(defn bound!
  "sets the working-set bound to `bytes` (1 MiB regions, at least 1) without installing the policy in the read rows —
   `run-policy!` runs it. :file mode under vs-eve-host --cache-path (the slab is per-page files), else :memory. nil"
  [bytes]
  (reset! -ws {:mode (if (mmap/slab-file-backed?) :file :memory)
               :bound (max 1 (quot bytes region-bytes)) :evicted [] :evicted-now 0 :evictions 0 :reloads 0 :runs 0})
  nil)

(defn working-set!
  "bounds the program's regions in memory to `bytes` (default VS_HEAP_CAPACITY) — 1 MiB each, at least 1 — and installs
   the policy in the read rows (vs.core/rt-tier-policy!): :file under vs-eve-host --cache-path, :memory elsewhere (the
   pages adopted through a tier). nil (bytes nil and no VS_HEAP_CAPACITY: the bound is removed)"
  ([] (working-set! (some-> (System/getenv "VS_HEAP_CAPACITY") parse-long)))
  ([bytes]
   (if (nil? bytes)
     (do (vs.core/rt-tier-policy! nil) (reset! -ws nil) nil)
     (do (bound! bytes)
         (vs.core/rt-tier-policy! run-policy!)
         nil))))

(defn tier-stats
  "{:mode :bound :evictions :reloads :runs :evicted …}: the working-set policy's counts (nil with no bound; :file mode adds
   :peak-pages, the most 4 KiB slab pages the host reported in memory when a run began, :peak-end the most when one
   ended, :header-evictions the header-only regions evicted with the DATA regions :evictions counts, and :evicted, the
   regions whose data was evicted and has not come back); in :memory mode
   :evictions and :reloads are the kernel's (kstat-tier), with :resident :claimed :reuses beside them"
  []
  (when-let [w (deref -ws)]
    (let [base (assoc (dissoc w :evicted :evicted-now) :evicted (:evicted-now w))]
      (if (= :memory (:mode w))
        (merge base (select-keys (kstat-tier) [:evictions :reloads :resident :claimed :reuses]))
        base))))

(defn pinned
  "(f) with an epoch pinned (vs.core/rt-epoch-begin / rt-epoch-end): no region the working-set policy evicts while f runs
   is reused before f returns. It delays region reuse and nothing more: it is never a correctness requirement, and a
   program never needs it to hold a value — a value a form holds always reads its own bytes (2026-10-13,
   master plan §8; the ns docstring's HELD VALUES)"
  [f]
  (let [e (vs.core/rt-epoch-pin)]
    (try (f) (finally (vs.core/rt-epoch-unpin e)))))

;; ── values past 2 GiB (C12) ──────────────────────────────────────────────────────────────────────────────────────
;; A window tier's slots: {:free [slot …] :mapped [slot …] oldest first :pending [[slot stamp] …]}. Inside a fault's serve
;; the tier only TAKES a slot (a free one, or a pending one past the epoch gate); slots are evicted only by `run-policy!`
;; between rows (as the :memory policy's evictions are: a guard retrying its row after a serve must not meet a region
;; reused under one of its arguments).

(defn- -window-ready
  "a pending slot whose page no pinned reader can see any more and no unit holds a value in (L04 MF1: a held value's
   region is never remapped under it — vs.core/rt-region-held?): [slot stamp], or nil"
  [pending]
  (first (filter (fn [[slot stamp]] (and (vs.core/rt-region-reusable? stamp) (not (vs.core/rt-region-held? slot)))) pending)))

(defn- -window-recycle!
  "between rows: evicts the oldest mapped slots of window st until `keep` slots are free or pending (each eviction stamped:
   its page no longer resolves), then moves the epoch on twice (rt-epoch-inc, the logical clock: a reader pinned before
   still holds the gate)"
  [st keep]
  (loop []
    (let [s (deref st)]
      (when (and (< (+ (count (:free s)) (count (:pending s))) keep) (seq (:mapped s)))
        (let [old (first (:mapped s))
              stamp (vs.core/rt-region-evict! old)]
          (swap! st (fn [x] (-> x (update :mapped (fn [m] (vec (rest m)))) (update :pending conj [old (or stamp 0)]))))
          (recur)))))
  (vs.core/rt-epoch-inc)
  (vs.core/rt-epoch-inc)
  ;; the sweep floor to the lowest pinned epoch, once per run (L14 unit 7 round 3, the round-2 audit's N-D): the gate
  ;; question (rt-region-reusable?) is a predicate and moves nothing; every question scans the ring from the floor
  (vs.core/rt-epoch-swept! (vs.core/rt-epoch-min-safe))
  nil)

(defn- -window-take!
  "inside a serve: a slot that may be mapped now — a never-used one, else a pending one past the epoch gate; throws when
   none is (every slot is mapped or waits on a pinned reader: a window smaller than what one pinned read holds)"
  [st n]
  (let [s (deref st)]
    (if (seq (:free s))
      (let [sl (first (:free s))] (swap! st update :free (fn [f] (vec (rest f)))) sl)
      (let [ready (-window-ready (:pending s))]
        (when (nil? ready)
          (throw (ex-info (str "vs.tier/window-tier: none of " n " window slots is free (each is mapped, waits on a pinned reader, or backs a value a unit holds)")
                          {:slots n})))
        (swap! st update :pending (fn [p] (vec (remove (fn [e] (= e ready)) p))))
        (first ready)))))

(defn window-tier
  "a tier over the slab directory's page files (vs-eve-host --cache-path; C12): index is {cid page-file-k} (k past slot
   2046 included). A page it names is mapped PRIVATE over one of n window slots (vs.mmap/page-window!, map-value-page!)
   and answered as the slot's region base: pm_serve registers it under its CID and the read goes on. Slots are recycled by
   `run-policy!` between rows — the oldest mapped evicted, mapped again only once no pinned reader can see its page. n
   defaults to VS_EVE_WINDOW_MB (64)"
  ([index] (window-tier index (or (some-> (System/getenv "VS_EVE_WINDOW_MB") parse-long) 64)))
  ([index n]
   (let [slots (mmap/page-window! n)
         st (atom {:free slots :all slots :mapped [] :pending [] :n n})]
     (swap! -windows conj st)
     (vs.core/rt-tier-policy! run-policy!)   ; the read rows recycle the slots between rows (a bound, if any, rides along)
     (fn [cid]
       (when-let [k (get index cid)]
         (let [slot (-window-take! st n)]
           (mmap/map-value-page! slot k)
           (swap! st update :mapped conj slot)
           slot))))))

;; ── platform page stores (C17, C16) ──────────────────────────────────────────────────────────────────────────────
(def -root-key "root")

(defn sql-store
  "a Durable Object's SQLite page store (vs.host sql): {:put (fn [cid text]) :get (fn [cid]) :name \"sql\"}"
  []
  (host/sql-exec "CREATE TABLE IF NOT EXISTS vs_pages (cid TEXT PRIMARY KEY, text TEXT)")
  {:name "sql"
   :put (fn [cid text]
          (host/sql-exec "INSERT INTO vs_pages (cid, text) VALUES (?, ?) ON CONFLICT(cid) DO UPDATE SET text = excluded.text"
                         [cid text]))
   :get (fn [cid] (let [r (host/sql-exec "SELECT text FROM vs_pages WHERE cid = ?" [cid])] (when (seq r) (get (first r) "text"))))})

(defn browser-store
  "the browser page's store: OPFS files page.<cid> when the host serves opfs, else IndexedDB store vs_pages (idb)"
  []
  (if (host/serves? :opfs)
    {:name "opfs" :put (fn [cid text] (host/opfs-write (str "page." cid) text)) :get (fn [cid] (host/opfs-read (str "page." cid)))}
    {:name "idb" :put (fn [cid text] (host/idb-put "vs_pages" cid text)) :get (fn [cid] (host/idb-get "vs_pages" cid))}))

(defn page-store-tier "the tier over a page store: its :get" [store] (:get store))

(defn save!
  "writes every page of this slab and the reference of v (under \"root\") to `store`: the number of pages written. The
   reference is made FIRST: it seals v, and with it every block v reaches that nothing had asked the digest of
   (kernel eve.vs THE PENDING COLLECTION SEAL), so no page is cut with a blank digest in a header a reader of v will
   read. Before (2026-12-25) the pages were cut first and carried them"
  [store v]
  (let [root (root-text v)
        ids (page-ids)]
    (doseq [cid ids] ((:put store) cid (page-text cid)))
    ((:put store) -root-key root)
    (count ids)))

(defn restore
  "the value `save!` left in `store`, read through the store's tier (installed here), or nil when it holds none"
  [store]
  (let [t ((:get store) -root-key)]
    (when t
      (reset! -store store)
      (install! (page-store-tier store))
      (root-value t))))

