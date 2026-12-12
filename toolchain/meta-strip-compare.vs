(ns vs.tool.meta-strip-compare
  "meta-strip-compare <eager-root> <lazy-root> — unit N's gate for THE LAZY DEF ROOT (docs/type-system/
   UN-one-number-system.md, its ledger; the coordinator's ruling of 2026-12-12 7:02 AM ET: every other unit's record
   byte-identical; each def root's fn.wasm byte-identical once $meta, its leaf and its export are removed; the removal
   is a .vs tool).

   Both roots are records trees (<root>/<ns>/<def>/, docs/build.md) minted from the same sources: <eager-root> by a
   builder without the lazy root, <lazy-root> by one with it. A record of the lazy tree is a LAZY ROOT when one of its
   modules exports `$meta` (vs.jit.wasm-builder meta-finish!: the def's metadata text as one leaf, a `() -> i32`
   function, the module's last). For a lazy root:
   - its eager twin has a `meta` module and the lazy record has none;
   - each module exporting `$meta`, stripped, equals its eager twin byte for byte. The strip removes the export entry,
     the last function and its body, the last import when it is that body's leaf global and no other body reads it,
     and the last type when it is `() -> i32` and no other function has it; each changed section's count and size
     are re-encoded, the size as a minimal LEB (the mint writes every size minimal);
   - its pos is byte-identical (a mark is relative to its body: `vs-pos 1 relative`);
   - its record's lines equal the eager record's, once the eager record's `meta` module and `meta` leaves, each
     stripped module's `module` line, and the stripped leaf's `leaf` line are taken out on both sides;
   - its deps hold no name the eager deps lack; the eager names it no longer holds (the meta statement's callees) are
     counted on the RESULT line, never a difference.
   Every other record is byte-identical file by file, and both trees hold the same records and files.
   A record of the lazy tree that still has a `meta` module STAYED EAGER (analyzer rule A: not a standing root, a
   declared or earlier-defined name, :dynamic, a value it does not print); each is named on a STAYED-EAGER line, with
   its meta module's keyword leaves (`:dynamic`, `:macro`, …) after the name.

   The roots are read from the guest root, the working directory `vs run` starts in: run it from a directory that
   holds both trees and name them relative to it (MEASURED 2026-12-12 7:48 AM ET: an absolute host path outside the
   working directory reads as no directory).

   Prints DIFFER and STAYED-EAGER lines, then one RESULT line. Exit 0 on PASS, 1 on FAIL, 2 on a usage error or an
   unreadable root."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.records :as rec]
            [vs.toolchain.wasm :as wasm]))

(b/init-bytes!)

(defn- say [s] (println (str "meta-strip-compare: " s)))

;; The module is written as PIECES: a vector of byte values, or {:a :e} the range [a, e) of the module read. The tool
;; runs on a pair before unit N's L1 as well as after it, and vs.core/byte-subs and vs.core/byte-count are L1's (N.1):
;; a pair before it has no such names (MEASURED 2026-12-12 7:56 AM ET, pair 95a011ef: `RUN-TRIP vs.core/byte-count`).
;; So the bytes are read with .charCodeAt and written with vs.toolchain.bytes put8 into one leaf of the pieces' total
;; size.
(defn- rng [a e] {:a a :e e})
(defn- plen [x] (if (map? x) (- (:e x) (:a x)) (count x)))
(defn- pieces-len [xs] (reduce (fn [n x] (+ n (plen x))) 0 xs))

(defn- emit "the pieces xs of module s as one byte string" [s xs]
  (let [out (b/leaf (pieces-len xs))]
    (reduce (fn [p x]
              (if (map? x)
                (loop [i (:a x) p p] (if (< i (:e x)) (recur (inc i) (b/put8 out p (.charCodeAt s i))) p))
                (reduce (fn [p c] (b/put8 out p c)) p x)))
            0 xs)
    out))

;; ── the strip ───────────────────────────────────────────────────────────────────────────────────────────

(defn- section-pieces "a section: its id, its payload's size as a minimal LEB, its payload's pieces" [id payload]
  (into [[id] (wasm/enc-u (pieces-len payload))] payload))

(defn- drop-entry
  "the payload of the vector section [q e) with its count one less and the bytes [a z) (one entry) left out"
  [s q e a z]
  [(wasm/enc-u (dec (wasm/uleb s q))) (rng (wasm/leb-end s q) a) (rng z e)])

(defn- last-leb-start "where the last of the LEB entries of the vector at q starts (the function section)" [s q]
  (let [n (wasm/uleb s q)]
    (loop [i 1 p (wasm/leb-end s q)] (if (< i n) (recur (inc i) (wasm/leb-end s p)) p))))

(defn- leb-start-before
  "where the LEB that ends just before p starts: every entry of the import section (and its count) ends in a byte
   below 0x80, so the bytes at 0x80 and above before p are the LEB's own"
  [s p]
  (loop [k (dec p)] (if (and (> k 0) (>= (.charCodeAt s (dec k)) 128)) (recur (dec k)) k)))

(defn- meta-export "the index of the module's function export `$meta`, or nil" [m]
  (loop [i 0]
    (cond (>= i (:nexports m)) nil
          (and (= 0 (wasm/export-kind m i)) (= (wasm/export-name m i) "$meta")) i
          :else (recur (inc i)))))

(defn- reads-global? "does a defined function of [lo hi) read or write global g" [m lo hi g]
  (loop [k lo]
    (cond (>= k hi) false
          (some (fn [x] (= x g)) (:globals (wasm/refs m k))) true
          :else (recur (inc k)))))

(defn strip
  "module bytes s less its `$meta` -> {:bytes the stripped module :leaf the index (among the global imports) of the
   leaf it took out, or nil}; nil when s exports no `$meta`. Refuses (ex-info) a `$meta` it cannot read: not the last
   function, or a body other than `global.get <g> · end` / `i32.const <x> · end` with no locals"
  [s]
  (let [m (wasm/parse s) s (:bytes m) xi (meta-export m)]
    (when xi
      (let [f (wasm/export-index m xi)
            _ (when-not (= f (dec (wasm/func-count m))) (wasm/refuse "$meta is not the last function" {:f f}))
            [es bs be] (wasm/body m f)
            op (.charCodeAt s (inc bs))
            _ (when-not (and (= 0 (.charCodeAt s bs)) (or (= op 0x23) (= op 0x41))
                             (= (wasm/leb-end s (+ bs 2)) (dec be)) (= 0x0b (.charCodeAt s (dec be))))
                (wasm/refuse "$meta's body is not global.get or i32.const, then end" {:f f}))
            gimps (filterv (fn [x] (= 3 (:kind x))) (:imports m))
            lastimp (peek (:imports m))
            g (when (= op 0x23) (wasm/uleb s (+ bs 2)))
            ;; a defined global would move down one with the import: the eager module's indices are not recoverable
            ;; by leaving out the import alone, and the comparison says so
            drop-g? (and (some? g) (= 0 (:nglobals m)) (= g (dec (count gimps))) (= 3 (:kind lastimp))
                         (not (reads-global? m (:nimp m) f g)))
            t (wasm/func-type m f)
            [ta tz] (wasm/type-range m t)
            drop-t? (and (= t (dec (:ntypes m))) (= (- tz ta) 4) (= 0x60 (.charCodeAt s ta)) (= 0 (.charCodeAt s (+ ta 1)))
                         (= 1 (.charCodeAt s (+ ta 2))) (= 0x7f (.charCodeAt s (+ ta 3)))
                         (not (some (fn [k] (= t (wasm/func-type m k))) (range 0 f))))
            parts (mapv (fn [[id q e h]]
                          (cond
                            (and (= id 1) drop-t?) (section-pieces 1 (drop-entry s q e ta tz))
                            (and (= id 2) drop-g?) (section-pieces 2 (drop-entry s q e (leb-start-before s (first (:module lastimp))) e))
                            (= id 3) (section-pieces 3 (drop-entry s q e (last-leb-start s q) e))
                            (= id 7) (let [x (wasm/export m xi)] (section-pieces 7 (drop-entry s q e (:start x) (:end x))))
                            (= id 10) (section-pieces 10 (drop-entry s q e es e))
                            :else [(rng h e)]))
                        (:sections m))]
        {:bytes (emit s (into [(rng 0 8)] (apply concat parts))) :leaf (when drop-g? g)}))))

;; ── the records ─────────────────────────────────────────────────────────────────────────────────────────

(defn- names "the sorted entries of directory d, or nil" [d] (let [xs (rec/list-dir d)] (when xs (vec (sort xs)))))
(defn- path [a x] (str a "/" x))
(defn- starts? [s p] (rec/starts? s p))

(defn- module-lines "the record's `module` lines -> [[role file] …]" [lines]
  (vec (keep (fn [l] (when (starts? l "module ") (let [fs (rec/fields l)] [(nth fs 1) (nth fs 2)]))) lines)))

(def ^:private st (atom {:records 0 :lazy 0 :stayed 0 :differ 0 :deps-dropped 0}))
(defn- bump [k n] (swap! st update k + n))
(defn- differ [id why] (bump :differ 1) (say (str "DIFFER " id " " why)))

(defn- same-files "every file of fs byte-equal in ed and ld" [id ed ld fs]
  (doseq [x fs]
    (when-not (= (rec/read-bytes (path ed x)) (rec/read-bytes (path ld x))) (differ id (str x " differs")))))

(defn- lazy-root [id ed ld ef lf stripped]
  (let [elines (rec/text-lines (rec/read-bytes (path ed "record")))
        llines (rec/text-lines (rec/read-bytes (path ld "record")))
        emods (module-lines elines) lmods (module-lines llines)
        meta-file (some (fn [[r x]] (when (= r "meta") x)) emods)
        roles (set (keep (fn [[r x]] (when (contains? stripped x) r)) lmods))
        drops (set (keep (fn [[r x]] (when-let [g (:leaf (get stripped x))] (str "leaf " r " " g " "))) lmods))
        keep-e? (fn [l] (not (or (starts? l "module meta ") (starts? l "leaf meta ")
                                 (and (starts? l "module ") (contains? roles (nth (rec/fields l) 1))))))
        keep-l? (fn [l] (not (or (and (starts? l "module ") (contains? roles (nth (rec/fields l) 1)))
                                 (some (fn [p] (starts? l p)) drops))))
        others (filterv (fn [x] (not (or (= x "record") (= x "deps") (= x meta-file) (contains? stripped x)))) ef)]
    (bump :lazy 1)
    (when (nil? meta-file) (differ id "carries $meta, and its eager twin has no meta module"))
    (when (some (fn [[r _]] (= r "meta")) lmods) (differ id "carries $meta and a meta module"))
    (when-not (= (filterv keep-e? elines) (filterv keep-l? llines)) (differ id "record lines differ past the strip"))
    (doseq [[x r] stripped]
      (when-not (= (:bytes r) (rec/read-bytes (path ed x))) (differ id (str x " differs once $meta is stripped"))))
    (when-not (= (set lf) (disj (set ef) meta-file))
      (differ id (str "files: eager " (pr-str ef) " lazy " (pr-str lf))))
    (same-files id ed ld (filterv (fn [x] (some (fn [y] (= x y)) lf)) others))
    (let [ed* (set (rec/text-lines (rec/read-bytes (path ed "deps"))))
          ld* (rec/text-lines (rec/read-bytes (path ld "deps")))]
      (doseq [x ld*] (when-not (contains? ed* x) (differ id (str "deps name " x " the eager record lacks"))))
      (bump :deps-dropped (- (count ed*) (count (set ld*)))))))

(defn- compare-record [id ed ld]
  (bump :records 1)
  (let [ef (names ed) lf (names ld)
        stripped (reduce (fn [acc x]
                           (if (and (> (count x) 5) (= (subs x (- (count x) 5)) ".wasm"))
                             (let [r (strip (rec/read-bytes (path ld x)))] (if r (assoc acc x r) acc))
                             acc))
                         {} lf)]
    (if (seq stripped)
      (lazy-root id ed ld ef lf stripped)
      (do (when (some (fn [l] (starts? l "module meta ")) (rec/text-lines (rec/read-bytes (path ld "record"))))
            (bump :stayed 1)
            ;; the meta module's keyword leaves (`\x02:dynamic`, `\x02:macro`, …) name what kept it eager
            (say (str "STAYED-EAGER " id
                      (apply str (keep (fn [x] (when (and (> (count x) 1) (= 2 (.charCodeAt x 0))) (str " " (subs x 1))))
                                       (rec/leaves-of (rec/read-record (rec/read-bytes (path ld "record"))) "meta"))))))
          (if (= ef lf) (same-files id ed ld ef) (differ id (str "files: eager " (pr-str ef) " lazy " (pr-str lf))))))))

(defn- compare-level
  "the entries of ea and la: a directory at depth 2 is a record, a file is compared as it is"
  [ea la id depth]
  (let [es (names ea) ls (names la)]
    (doseq [x (distinct (sort (concat es ls)))]
      (let [e (path ea x) l (path la x) xid (if (= id "") x (str id "/" x))]
        (cond (not (some (fn [y] (= x y)) es)) (differ xid "only in the lazy tree")
              (not (some (fn [y] (= x y)) ls)) (differ xid "only in the eager tree")
              (not (= (rec/dir? e) (rec/dir? l))) (differ xid "a directory on one side only")
              (not (rec/dir? e)) (when-not (= (rec/read-bytes e) (rec/read-bytes l)) (differ xid "differs"))
              (= depth 1) (try (compare-record xid e l)
                               (catch Exception ex (differ xid (str "REFUSED " (ex-message ex)))))
              :else (compare-level e l xid (inc depth)))))))

(defn run [args]
  (if (not= 2 (count args))
    (do (say "usage: meta-strip-compare <eager-root> <lazy-root>") 2)
    (let [[ea la] args]
      (if (not (and (rec/dir? ea) (rec/dir? la)))
        (do (say (str "ERROR a root is not a directory: " ea " " la)) 2)
        (do (compare-level ea la "" 0)
            (let [r @st]
              (say (str "RESULT " (if (= 0 (:differ r)) "PASS" "FAIL") " records " (:records r) " lazy " (:lazy r)
                        " stayed-eager " (:stayed r) " differ " (:differ r) " deps-dropped " (:deps-dropped r)))
              (if (= 0 (:differ r)) 0 1)))))))

(System/exit (run (vec *command-line-args*)))
