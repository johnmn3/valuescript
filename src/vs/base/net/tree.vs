(ns vs.base.net.tree
  "vs.base.net.tree — a network atom's collections on ValueScript, read through the kernel's own collections: eve.net.atom's
   :tree for the VS host (vs.atom/at installs it). The network tier is eve's disk tier with the object store as the disk:
   the same blocks, the same reads, the SHA in place of the slab offset (operator, 2026-12-05).

   OPEN. A collection entry of the atom's snapshot is the kernel's 64-byte slot naming its root block by content
   (eve.net.snapshot: CID 0, inner 0, VERSION 3 @22, FLAGS ACTIVE @24, the key @32). `open` hands that slot to the
   kernel (vs.core/rt-slot-value): the value is the kernel's collection at the block the SHA table holds under the key —
   or, when no block is adopted there yet, the by-content fault, served by the block tier below, and the read retried.
   Every child slot of an adopted block is again a reference by content (eve.vs eve_block_adopt), so get / nth / seq
   over the value read each block the first time they reach it, by its key, and never again. There is no wrapper type:
   the value IS the kernel's map, set, vector or list.

   THE BLOCK TIER. The kernel asks the slab's tier fn (vs.core/rt-page-tier!) for a missing block with the 64 hex
   digits of its key (program_runtime.vs pm_serve's block tier). `serve!` fetches the key with its unresolved siblings
   — up to 32 keys in one presign batch and one round of GETs, straight from the store through the atom's own platform
   (eve.net.blobs/fetch-block-parts: each checked against its key, decrypted under the atom's gak) — and adopts each
   (vs.core/rt-block-adopt!: rebuilt and re-sealed against its key; a RECORD, eve.net.route kind 4, with its attested
   band through vs.core/rt-block-adopt-record!, its key SHA-256(image ‖ band)). A block's SIBLINGS are its PARENT
   block's other children, in slot order: a miss fetches the key and its parent's unresolved children, 32 at most
   (forward from its slot, then back from it), and nothing another parent names — VSv1's phase 2 (sio_net.js
   _collectUnresolvedSiblings; atom.broker docs/tiered-atom/README.md constraint 6: \"a single unresolved child triggers
   fetch of all unresolved slots in its parent node (up to 32) in one parallel round\"). One family is wider: the
   elements one vector node's batch brought in, whose descendants are read a level at a time across the elements —
   every element's first child, then every element's second, … (`column`), so a window is one field across the leaf,
   as mirror9's viewport read a leaf's messages, then their maps, then their data, 32 a round. A family never leaves
   its vector node. MEASURED before (2026-12-09, live mirror v2): the siblings were the keys named by every block
   adopted in the same batch, cut in runs of 32, and three channels' message vectors adopted in one batch shared runs —
   a click on #announcements fetched 244 blocks in 14 rounds, 112 message maps for 32 shown, 54 of them from channels
   not clicked. The tier is the slab's block tier
   (vs.base.net.pages/block-tier!: the page tier beside it, asked with a page CID's 32 hex digits, is kept); a key the
   registry does not name (no network atom opened a tree reaching it) is not served, and reads as the fault.

   HYDRATE. The skeleton a writer names (WIRE.md §4: the branch blocks) is adopted ahead of use, a run of 32 at a time.

   ENCODE. A swap's new value is cut into blocks by the kernel's own walk (vs.base.net.walk): the blocks the SHA table
   already holds (adopted from the store), the blocks the handle's tally counts (it wrote or read them under the value
   replaced) and the slots still named by content (never read: in the store by construction) are not walked into, so
   only the changed paths are imaged.

   BYTES. eve.net's bytes are eve.bin binaries (eve's U2, 2026-12-09): the parts a fetch answers and the images, bands
   and blocks this tree hands eve.net.atom are eve's Bin, a view over the kernel's binary (B1: eve's flat-io chunk on VS
   is one) — `ebin` views a B1 (no copy) and `b1` answers the B1 under a Bin (the chunk when the Bin views all of it,
   else the kernel's cut of its bytes) for the kernel's rows. No vector of 0..255 crosses this edge.

   NAMED LIMITS. The registry keeps a key → {atom, sibling list} entry for every key a block adopted here names (a slab
   atom: every thread's fault reads it; the tier's side index, never a field of a block); it is never trimmed while the
   program runs. A key two parents name keeps the first parent's list." {:vs/lang true}
  (:require [vs.base.bin :as bytes]
            [vs.base.net.walk :as walk]
            [vs.base.net.pages :as pages]
            [vs.base.net.snapshot :as snap]
            [eve.bin :as eb]
            [eve.net.blobs :as blobs]
            [eve.net.run :as run]))

(defn- ebin "the kernel's binary b as eve's binary: eve.bin's view over it, no copy (nil as nil)" [b]
  (when (some? b) (eb/view-bytes b 0 (count b))))

(defn- b1
  "eve's binary x as the kernel's binary (B1): the chunk a Bin views when it views all of it, else the kernel's cut of
   the viewed bytes (one copy); a Bin over a domain's block its bytes copied once; a B1 as itself; nil as nil"
  [x]
  (cond (nil? x) nil
        (binary? x) x
        :else (let [c (.-c x) off (.-off x) n (eb/length x)]
                (if (binary? c)
                  (if (and (zero? off) (= n (count c))) c (vs.core/rt-bin-sub c off (+ off n)))
                  (binary (eb/->bytes x))))))

(def RUN "the most keys one fault fetches: the missed block and its unresolved siblings" 32)

;; key → {:at {:cfg :platform} :sibs [keys] :vec bool :fam bool} — the atom whose tree names the key, and the sibling
;; list it is fetched from: its parent block's children in slot order (:vec when that parent is a vector node), or a
;; level of a vector leaf's element family (:fam). A side index of the tier, never a field of a block
(def -registry (atom {}))
;; the receipts: faults served, blocks adopted, batches fetched
(def -stats (atom {:faults 0 :adopted 0 :batches 0}))

(defn stats "{:faults the by-content faults served · :adopted blocks adopted · :batches fetch rounds}" [] (deref -stats))

(defn- resident? [k] (some? (vs.core/rt-block-lookup k)))

(def ^:private VEC-ROOT-LEN "a vector root's wire image: 17 bytes and its root and tail slots" (+ 17 (* 2 (vs.core/rt-extcid-sha-size))))

(defn- vec-node?
  "a vector's interior or leaf node (eve.net.codec T-VEC, not the root's image): its children are nodes or elements"
  [img]
  (let [img (b1 img)]
    (and (= walk/T-VEC (bytes/at img 0)) (not= VEC-ROOT-LEN (bytes/len img)))))

(defn- column
  "lists interleaved by position: every list's first key, then every list's second, … — a level of an element family,
   so a window of it holds one field across the leaf's elements"
  [lists]
  (let [n (reduce max 0 (map count lists))]
    (vec (mapcat (fn [j] (keep (fn [l] (when (< j (count l)) (nth l j))) lists)) (range n)))))

(defn- window
  "k and the unresolved keys of its sibling list sibs, at most RUN: from k's slot forward, then back from it"
  [k sibs]
  (let [i (or (first (keep-indexed (fn [j x] (when (= x k) j)) sibs)) 0)
        order (concat (subvec sibs i) (reverse (subvec sibs 0 i)))]
    (vec (take RUN (distinct (cons k (remove (fn [x] (or (= x k) (resident? x))) order)))))))

(defn- note-children!
  "the keys the blocks ks (their images imgs, {key image}, eve's binaries) name, registered under the atom at: each block's
   children as one sibling list, or — fam? — all their children as one family level (column)"
  [at ks imgs fam?]
  (let [kids (mapv (fn [k] (walk/child-keys (b1 (get imgs k)))) ks)
        groups (if fam?
                 [{:sibs (vec (distinct (column kids))) :vec false :fam true}]
                 (map (fn [k ck] {:sibs (vec (distinct ck)) :vec (vec-node? (get imgs k)) :fam false}) ks kids))
        ;; the keys each list names that no block resident here answers and no entry holds yet
        want (vec (keep (fn [g] (let [ks (vec (remove resident? (:sibs g)))] (when (seq ks) [ks (assoc g :at at)])))
                        groups))]
    (swap! -registry
           (fn [r] (reduce (fn [r [ks e]] (reduce (fn [r k] (if (contains? r k) r (assoc r k e))) r ks)) r want)))))

(defn- adopt!
  "the block under k adopted from its parts ({:body :band}): a RECORD (eve.net.route kind 4, its band beside its image)
   through vs.core/rt-block-adopt-record! — its band written into the block before the re-seal, which covers it — any
   other block through vs.core/rt-block-adopt!. The kernel's code: an offset, or a negative"
  [k {:keys [body band]}]
  (if (some? band)
    (vs.core/rt-block-adopt-record! (b1 body) (b1 band) k)
    (vs.core/rt-block-adopt! (b1 body) k)))

(defn- adopt-all!
  "fetches ks (none resident) from the atom at's store in one batch and adopts each under its key; their children noted:
   as one family level when e (the registry entry ks were drawn from; nil for a hydrate) is a family level, or a vector
   node's elements; else each block's own"
  [at ks e]
  (when (seq ks)
    (let [parts (run/run (:platform at) (blobs/fetch-block-parts (:cfg at) ks))
          imgs (into {} (map (fn [[k p]] [k (:body p)])) parts)]
      (doseq [k ks]
        (let [off (adopt! k (get parts k))]
          (when (< off 0)
            (throw (ex-info (str "block " (subs k 0 16) "… not adopted (code " off ")") {:sha k :code off})))))
      (swap! -stats (fn [s] (-> s (update :adopted + (count ks)) (update :batches inc))))
      ;; the small value children these blocks carried inline (eve.net.route kind 5: learned into the cfg's inline
      ;; index as each parent was believed) adopted now — they cost no request, so no read faults on them later
      (let [inl (vec (keep (fn [k] (when-not (resident? k)
                                     (when-let [bs (blobs/inline-of (:cfg at) k)] [k bs])))
                           (distinct (mapcat (fn [[_ img]] (walk/child-keys (b1 img))) imgs))))]
        (doseq [[k bs] inl]
          (let [off (adopt! k {:body bs :band nil})]
            (when (< off 0)
              (throw (ex-info (str "inline block " (subs k 0 16) "… not adopted (code " off ")") {:sha k :code off})))))
        (when (seq inl) (swap! -stats update :adopted + (count inl))))
      (note-children! at ks imgs
                      (and (some? e)
                           (or (:fam e) (and (:vec e) (not-any? (fn [k] (vec-node? (get imgs k))) ks)))))))
  nil)

(defn serve!
  "the block tier's answer for key k (64 hex): k and its unresolved siblings (window: its parent's children, or its
   family level), at most RUN, fetched and adopted. true when k is the registry's, nil when not (another tier's)"
  [k]
  (when-let [e (get (deref -registry) k)]
    (swap! -stats update :faults inc)
    (adopt-all! (:at e) (window k (:sibs e)) e)
    true))

(def -installed (atom false))

(defn install!
  "makes serve! the slab's block tier, once (vs.base.net.pages/block-tier!: the page tier beside it is kept)"
  []
  (when-not (deref -installed)
    (reset! -installed true)
    (pages/block-tier! serve!))
  nil)

(defn open
  "the collection whose root block is under key, in the store of the atom cfg names (through platform): the kernel's
   own collection, its blocks read as they are reached"
  [platform cfg key]
  (install!)
  (let [at {:cfg cfg :platform platform}]
    (swap! -registry (fn [r] (if (contains? r key) r (assoc r key {:at at :sibs [key] :vec false :fam false}))))
    (vs.core/rt-slot-value (snap/slot key))))

(defn hydrate!
  "the skeleton's blocks keys (64 hex each) the slab lacks adopted, a batch of RUN at a time. The count adopted"
  [platform cfg keys]
  (install!)
  (let [at {:cfg cfg :platform platform}
        want (vec (distinct (remove resident? keys)))]
    (doseq [ks (partition-all RUN want)] (adopt-all! at (vec ks) nil))
    (count want)))

(defn image
  "the wire image of the block the slab holds under key, as eve's binary (eve.net.codec reads it); nil when none. A value
   block (a string, keyword, flat number) is no collection the kernel images (rt-block-image-bin answers nil): its wire
   form is its canonical bytes (walk/value-canon). MEASURED before (2026-12-06, probe pair 175af44ea7abd744): a writer
   whose new value shares a string with a block an earlier reader adopted got [] for it, and eve.net.atom's hold threw
   \"nth: index out of bounds: 16\" in codec/child-keys (a 1,000-element vector written after another was read)"
  [key]
  (when-let [off (vs.core/rt-block-lookup key)]
    (let [img (vs.core/rt-block-image-bin off)
          img (if (and (some? img) (pos? (bytes/len img))) img (walk/value-canon off))]
      (when (some? img) (ebin img)))))

(defn band
  "the attested band (eve's binary) of the record the slab holds under key — an ATTESTED block (aegis FORMAT.md §2.6),
   stored as eve.net.route's RECORD blob — or nil"
  [key]
  (when-let [off (vs.core/rt-block-lookup key)]
    (when-let [b (walk/band-at off)] (ebin b))))

(defn encode
  "{:key :rec nil :blocks {key image} :bands {key band} :local (fn [key] image-or-nil) :local-band (fn [key]
   band-or-nil)} of collection v, every image and band eve's binary: its root key and the blocks of its changed paths (the kernel's
   walk, not entering a block the handle's tally counts — held?: written or read under the value it replaces, so in the
   store and routed by this handle — or a slot still named by content); :bands the records among them (each its
   attested band: eve.net.route kind 4), :local-band the band of a record of v's own tree.
   A block the slab holds but this handle does not count (another handle wrote or read it) is walked and imaged: eve.net
   routes a block by the handle's own route index, so a cut there has no route. MEASURED before (U8, 2026-12-10):
   the cut was (or adopted? held?), and a second handle writing the value a first one had written and read back walked
   to its root alone — net_block_root_test's second deftest threw `eve.net.atom: no route for seal b8f00a6f…`"
  [v _rec0 held?]
  (let [w (walk/walk v held?)
        local (walk/images-of (:offs w))]
    {:key (:root w) :rec nil :blocks (into {} (map (fn [[k b]] [k (ebin b)])) (:blocks w))
     :bands (into {} (map (fn [[k b]] [k (ebin b)])) (:bands w))
     :local-band (fn [k] (when-let [off (get (:offs w) k)] (when-let [b (walk/band-at off)] (ebin b))))
     ;; :local — a key → the image of a block of v's own tree, the cut ones and every block beneath them included
     ;; (walk/images-of): the writer's tally holds the whole value it wrote, not only the blocks a reader adopted
     :local (fn [k] (when-let [img (local k)] (ebin img)))}))

(defn tree
  "eve.net.atom's :tree for a network atom run over platform"
  [platform]
  {:open (fn [cfg key] (open platform cfg key))
   :encode encode
   :image image
   :band band
   :hydrate (fn [cfg keys] (hydrate! platform cfg keys))})
