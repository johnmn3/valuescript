(ns persistence-page
  "L14 C16 (G4) in a real page (vs/term/hosts/browser/dom.html, driven by persistence_test.cjs): the page persists the
   program's pages in OPFS, with IndexedDB where OPFS is absent (VSv1's OPFS L3 and IndexedDB tiers). First load: a
   10,000-entry map built and saved (vs.tier browser-store, save!) — `WROTE <pages> <store>`. After a reload, under the
   plan's 64-page bound (vs.tier/working-set!, :memory mode — a browser's wasm memory never gives a page back, so the bound
   is LOGICAL: past it the oldest adopted pages are written back and their regions reused by the next adoptions, L14 unit
   7), the program finds the root and reads the map back through the store's tier — `READ:equal <store> adoptions:<n>`;
   then `BOUND:bounded resident:<r> claimed:+<c>` when the adopted pages resident stay <= 64 and the regions the reads
   claimed stay <= 64 + 4 (the page table, the free list, the 2-epoch margin), else `BOUND:unbounded …`; then the same
   map read twice more under a 4-page bound — `EVICT:<evictions> reloads:<n> reuses:<n> claimed:+<c> equal:<bool>`: the
   policy evicts, the kernel reuses evicted regions, every read is equal; then `ACROSS:` (below) — the map read a hundred
   keys at a time under the 4-page bound, regions reused DURING the read. No read is pinned: a held value reads its own
   bytes with no program pin (2026-10-13, master plan §8). BOUND states the map's page count (`pages:`, the
   CID table's entries: the distinct pages the read faulted in) — the 64-page leg evicts only when it exceeds 64. What the
   page measures is claimed regions and
   the CID table's adopted pages (a wasm memory's byte size never shrinks; RSS is not the observable here)."
  (:require [vs.tier :as tier]
            [vs.mmap :as mmap]))

(defn- want [i] (* 7 i))

(defn- read-equal?
  "the map `save!` left in store, read back whole, unpinned: equal?"
  [store]
  (let [m (tier/restore store)]
    (boolean (and m (every? (fn [i] (= (want i) (get m i))) (range 10000))))))

;; M4 (the unit-7 audit): evicted regions are reused DURING the read. The map is read a hundred keys at a time, each hundred
;; re-reading the root from its text (vs.tier/root-value), the policy run between hundreds; nothing is pinned (a value a form
;; holds reads its own bytes with no program pin — vs/docs/semantics.md, the working set).
;; `ACROSS:<equal> reuses:<during the read> evictions:<n> resident:<r>`.
(defn- read-across [store]
  (let [t ((:get store) "root")
        k0 (tier/kstat-tier)
        ok (loop [i 0 ok true]
             (if (>= i 10000)
               ok
               (let [ok2 (let [m (tier/root-value t)]
                           (boolean (and m (every? (fn [j] (= (want j) (get m j))) (range i (+ i 100))))))]
                 (tier/run-policy!)
                 (recur (+ i 100) (and ok ok2)))))
        k1 (tier/kstat-tier)]
    (str "ACROSS:" ok " reuses:" (- (:reuses k1) (:reuses k0)) " evictions:" (- (:evictions k1) (:evictions k0))
         " resident:" (:resident k1))))

(let [store (tier/browser-store)]
  (if (nil? ((:get store) "root"))
    (println (str "WROTE " (tier/save! store (zipmap (range 10000) (map want (range 10000)))) " " (:name store)))
    (let [c0 (mmap/claimed-regions)
          _ (tier/working-set! (* 64 1048576))
          ok (read-equal? store)
          _ (tier/run-policy!)
          k (tier/kstat-tier)
          grew (- (:claimed k) c0)]
      (println (str "READ:" (if ok "equal" "differs") " " (:name store) " adoptions:" (:adoptions (tier/stats))))
      (println (str "BOUND:" (if (and ok (<= (:resident k) 64) (<= grew (+ 64 4))) "bounded" "unbounded")
                    " resident:" (:resident k) " claimed:+" grew " pages:" (:entries k) " evictions:" (:evictions k)))
      (tier/working-set! (* 4 1048576))
      (let [c1 (mmap/claimed-regions)
            ok1 (read-equal? store)
            _ (tier/run-policy!)
            ok2 (read-equal? store)
            _ (tier/run-policy!)
            k2 (tier/kstat-tier)]
        (println (str "EVICT:" (:evictions k2) " reloads:" (:reloads k2) " reuses:" (:reuses k2)
                      " claimed:+" (- (:claimed k2) c1) " resident:" (:resident k2) " equal:" (and ok1 ok2)))
        (println (read-across store))))))
