(ns vs.toolchain.release
  "vs.toolchain.release — the records-image release model (docs/release-model-PLAN.md; John 2026-12-06 2:00 / 2:08 /
   2:11 PM ET): a frozen base jar (a.b.c) plus an ordered delta chain (a.b.c.d), one manifest naming both by sha256,
   and the capability gate (PLAN §11) run at delta cut, at refreeze, at hydrate and at upgrade.

   Promoted from the image-runner spike's docs/image-runner/image_jar.vs (its delta-chain / chain-check /
   overlay-chain / refreeze verbs), with two fixes found on promotion: (1) a refreeze of the full set (110,905 entries)
   was written with classic end records (jar/zip-store: 16-bit entry counts), so the base and every refreeze are now
   ZIP64 (image-store) and read back by `entries` (classic or ZIP64); (2) the spike's jars claimed caps `{:vs #{}}`
   that nothing proved — every delta and refreeze now carries the proven per-record reach and a :cap-verdict.

   Everything here is pure over bytes (byte strings) and maps; the file and fetch side is toolchain/release.vs.

   Shapes:
     jar entries       {name bytes} — records/<ns>/<name>/{record,deps,*.wasm}, META-INF/vs/caps.edn,
                       META-INF/vs/image.manifest (the boot manifest: `<entry> <fn|form> <name> [<arm> [<fname>]]` rows, one
                       a record module, see boot-rows), META-INF/vs/delta.manifest
                       (`<entry> <fn|form> <name> <basis>` rows: basis \"base\" or the sha16 of the delta it was edited from)
     delta caps.edn    :image {:delta true :base <sha> :parent <sha> :library <lib> :owner-grants #{lib…}
                       :touches {record basis} :reach {record #{cap…}} :cap-verdict {:ok :checked :against <bundle sha>}}
     caps bundle       {lib {:library lib :namespaces #{ns…} :caps #{cap…} :dynamic bool}} (release/caps/**.caps.edn)
     RELEASE.edn       {:version :base {:version :sha256 :bytes :at} :chain [{:d :sha256 :parent :library :touches
                       :cap-verdict :at}] :caps {:bundle <sha> :libs {lib sha}} :cap-changes [{:at :library :from :to
                       :added :removed :by :why}] :engine {} :toolchain {}}"
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.caps :as caps]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.wasm :as wasm]
            [vs.cap :as cap]))

(b/init-bytes!)

(defn- fail [kind msg data] (throw (ex-info msg (assoc data :type kind))))

(defn sha16 [s] (subs s 0 16))

(defn render [x] (str (model/render-edn x) "\n"))

;; ── zip: STORE, sorted, classic or ZIP64 ─────────────────────────────────────────────────────────────────────────────

(defn- u16 [v] (b/bytes-of-ints [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)]))
(defn- u32 [v] (b/bytes-of-ints [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)
                                 (bit-and (unsigned-bit-shift-right v 16) 255) (bit-and (unsigned-bit-shift-right v 24) 255)]))
(defn- u64 [v] (b/join-bytes [(u32 v) (u32 0)]))
(defn- u64-at [s p] (+ (b/u32-at s p) (* 4294967296 (b/u32-at s (+ p 4)))))

(defn- end-of
  "[entries cd-offset zip64?] from jar bytes (no comment)"
  [bs]
  (let [n (vs.core/byte-count bs)]
    (when (or (< n 22) (not= (b/u32-at bs (- n 22)) 101010256))
      (fail :release/bad-zip "not a STORE jar (no end record in its last 22 bytes)" {}))
    (if (= (b/u16-at bs (- n 12)) 65535)
      (let [zo (u64-at bs (- n 34))] [(u64-at bs (+ zo 32)) (u64-at bs (+ zo 48)) true])
      [(b/u16-at bs (- n 12)) (b/u32-at bs (- n 6)) false])))

(defn entries
  "name -> bytes of a classic or ZIP64 STORE jar"
  [bs]
  (let [[nents cd-off _] (end-of bs)]
    (loop [i 0 q cd-off out {}]
      (if (= i nents)
        out
        (let [size (b/u32-at bs (+ q 20)) nl (b/u16-at bs (+ q 28)) xl (b/u16-at bs (+ q 30)) cl (b/u16-at bs (+ q 32))
              off (b/u32-at bs (+ q 42)) nam (vs.core/byte-subs bs (+ q 46) (+ q 46 nl))
              data (+ off 30 (b/u16-at bs (+ off 26)) (b/u16-at bs (+ off 28)))]
          (when (not= (b/u16-at bs (+ q 10)) 0) (fail :release/bad-zip (str nam " is not STORE") {}))
          (recur (inc i) (+ q 46 nl xl cl) (assoc out nam (vs.core/byte-subs bs data (+ data size)))))))))

(defn image-store
  "a STORE jar of {name bytes}, sorted by name, DOS time 0, ZIP64 end records (any entry count; sizes under 4 GiB).
   Byte-reproducible: the same map gives the same bytes."
  [ents]
  (let [sorted (vec (sort (keys ents)))]
    (loop [i 0 locals [] centrals [] off 0]
      (if (= i (count sorted))
        (let [cd (b/join-bytes centrals) n (count locals) z64-off (+ off (vs.core/byte-count cd))]
          (b/join-bytes (concat locals
                                [cd (u32 101075792) (u64 44) (u16 45) (u16 45) (u32 0) (u32 0) (u64 n) (u64 n)
                                 (u64 (vs.core/byte-count cd)) (u64 off) (u32 117853008) (u32 0) (u64 z64-off) (u32 1)
                                 (u32 101010256) (u16 0) (u16 0) (u16 65535) (u16 65535) (u32 (vs.core/byte-count cd)) (u32 off) (u16 0)])))
        (let [nm (nth sorted i) d (or (get ents nm) "") crc (jar/crc32 d) sz (vs.core/byte-count d)
              rec (b/join-bytes [(u32 67324752) (u16 20) (u16 0) (u16 0) (u16 0) (u16 0) (u32 crc) (u32 sz) (u32 sz)
                                 (u16 (vs.core/byte-count nm)) (u16 0) nm d])]
          (recur (inc i) (conj locals rec)
                 (conj centrals (b/join-bytes [(u32 33639248) (u16 45) (u16 20) (u16 0) (u16 0) (u16 0) (u16 0)
                                               (u32 crc) (u32 sz) (u32 sz) (u16 (vs.core/byte-count nm)) (u16 0) (u16 0) (u16 0)
                                               (u16 0) (u32 0) (u32 off) nm]))
                 (+ off (vs.core/byte-count rec))))))))

(def meta-caps "META-INF/vs/caps.edn")
(def meta-manifest "META-INF/vs/image.manifest")
(def meta-delta "META-INF/vs/delta.manifest")

(defn- meta-entry? [nm] (str/starts-with? nm "META-INF/"))

(defn jar-image
  "the :image map of a jar's caps.edn (nil when absent)"
  [ents]
  (let [c (get ents meta-caps)] (when c (:image (read-string c)))))

;; ── records: name, leaves, deps ──────────────────────────────────────────────────────────────────────────────────────

(defn- lines [s] (if (nil? s) [] (vec (remove (fn [l] (= l "")) (str/split-lines s)))))

(defn- quoted
  "the text between the first and the last double quote of a line (raw, escapes kept)"
  [l]
  (let [i (str/index-of l "\"") j (str/last-index-of l "\"")]
    (when (and i j (< i j)) (subs l (inc i) j))))

(defn record-name [text]
  (some (fn [l] (when (str/starts-with? l "name ") (subs l 5))) (lines text)))

(defn record-ns
  "the namespace a record name's caps are judged under: vs.toolchain.caps/record-ns, the one rule the records check shares"
  [nm]
  (caps/record-ns nm))

(defn record-key
  "a record's name as a caps file spells it: an encoded symbol's leading \\x01 dropped (record-ns reads it the same way)"
  [nm]
  (if (and (seq nm) (= 1 (.charCodeAt nm 0))) (subs nm 1) nm))

(defn record-leaves
  "the names a record's `leaf <role> <n> \"<text>\"` rows carry (the l.<text> imports of its modules)"
  [text]
  (vec (keep (fn [l] (when (str/starts-with? l "leaf ") (quoted l))) (lines text))))

(defn- dir-record
  "[name record] of the directory d's files ({file bytes}), or nil when d holds no record"
  [d files]
  (when-let [text (get files "record")]
    [(or (record-name text) d)
     {:dir d :record text :deps (lines (get files "deps"))
      :modules (into {} (keep (fn [[f v]] (when (str/ends-with? f ".wasm") [(str d "/" f) v])) files))}]))

(defn- split-path
  "[dir file] of an image entry name, or nil for a META-INF/ entry or one at the top"
  [k]
  (let [i (str/last-index-of k "/")]
    (when (and i (not (meta-entry? k))) [(subs k 0 i) (subs k (inc i))])))

(defn- entries-by-dir
  "{dir {file bytes}} of an entry map (image-records' grouping): the keys sorted, each run of one directory's files built
   into its map once (a directory that sorts in two runs, as a/x, a/x/y, a/x0 puts a in two, merges them). MEASURED
   2026-12-13 (the record proof, wasmtime, slab growth over the grouping in a fresh process, the real 9,721-record
   subset): a reduce of update over one growing map 124 MB (and ~60 KB a record past what the records hold at the full
   tree, so check --caps peaked 1.92 GB at 19,441 records and ran the 2 GiB slab out at 22,436, land-next); sorting
   [dir file value] triples first 218 MB; this 105 MB (built with reduce/assoc and no [k v] pair a file: 3-way, on 4,000 synthetic records: pairs 7.9 KB a record, p2 without file maps 4.2 KB). test/vs/record_proof_slab_test.vs pins the growth a record."
  [ents]
  (let [ks (sort (filter (fn [k] (and (str/index-of k "/") (not (meta-entry? k)))) (keys ents)))
        dir-of (fn [k] (subs k 0 (str/last-index-of k "/")))
        files-of (fn [grp] (reduce (fn [m k] (assoc m (subs k (inc (str/last-index-of k "/"))) (get ents k))) {} grp))]
    (reduce (fn [m grp] (let [d (dir-of (first grp)) fm (files-of grp)]
                          (assoc m d (if-let [x (get m d)] (into x fm) fm))))
            {} (partition-by dir-of ks))))

(defn image-records
  "{record-name {:dir :record :deps [callee…] :modules {entry bytes}}} of a jar-entry map (or a laid-out tree's map):
   one pass over the keys sorted, a record per run of one directory's files, built straight from the keys with no
   per-directory file map (the proof's slab, 8,000 synthetic records: 5.0 KB a record against 9.0 KB through
   entries-by-dir; test/vs/record_proof_slab_test.vs). A directory whose files sort in two runs (a/x, a/x/y, a/x0)
   is two runs: their modules are merged."
  [ents]
  (let [ks (sort (filter (fn [k] (and (str/index-of k "/") (not (meta-entry? k)))) (keys ents)))
        dir-of (fn [k] (subs k 0 (str/last-index-of k "/")))
        run-pair (fn [grp]
                   (let [d (dir-of (first grp)) text (get ents (str d "/record"))]
                     (when text
                       [(or (record-name text) d)
                        {:dir d :record text :deps (lines (get ents (str d "/deps")))
                         :modules (reduce (fn [m k] (if (str/ends-with? k ".wasm") (assoc m k (get ents k)) m)) {} grp)}])))
        pairs (vec (keep run-pair (partition-by dir-of ks)))
        res (into {} pairs)]
    (if (= (count res) (count pairs))
      res
      (into {} (vals (reduce (fn [m [nm r]]
                               (let [d (:dir r) x (get m d)]
                                 (assoc m d [nm (if x (update r :modules (fn [a] (into (:modules (second x)) a))) r)])))
                             {} pairs))))))

;; ── the boot manifest: what a fresh boot loads from the image's records ──────────────────────────────────────────────
;; META-INF/vs/image.manifest is the manifest a loader walks (vs-boot --manifest, vs-embed --manifest, the Node host):
;; one line per record MODULE, `<entry> <fn|form> <name> [<arm> [<fname>]]` — the line src/engine/aot/vs-boot.c's
;; write_manifest prints. A fn line carries its arm (the record's `arity=`, already + 64, | 65536 for `rest=1`) and,
;; when the module's publication name is not the record's, its `fname=` (%xx-escaped, as the record writes it): the
;; loader names the row (docs/dynamic-link-abi.md §4.5) before the module loads, so a delta's new body is the one a
;; Var answers after a fresh boot. A line without an arm is loaded and not named (core.vs's records: the image holds
;; their Vars). Only `.wasm` module lines are rows: a record, its deps, a built/ stamp and a kernel body (k1.body) are
;; not modules.

(def boot-sources
  "the sources whose records a base's boot manifest lists: core.vs (docs/image-runner-REPORT.md §2m, the core boot:
   `vs-boot --write-manifest records src/vs/core.vs`, 2830 definitions, 3212 modules); every other record a delta
   touches is added by fold"
  #{"src/vs/core.vs"})

(defn- field [l k]
  (some (fn [t] (when (str/starts-with? t k) (subs t (count k)))) (str/split l #" ")))

(defn record-boot-rows
  "the boot-manifest rows of the record at dir (its `module` lines naming a .wasm file, in line order)"
  [dir text]
  (let [nm (record-name text)]
    (vec (keep (fn [l]
                 (when (str/starts-with? l "module ")
                   (let [ts (str/split l #" ") file (get ts 2 "")]
                     (when (str/ends-with? file ".wasm")
                       (let [kind (or (parse-long (or (field l "kind=") "1")) 1)
                             form (or (= kind 0) (= kind 2))
                             ar (when-not form (field l "arity="))
                             arm (if ar (+ (parse-long ar) (if (field l "rest=") 65536 0)) 0)
                             fname (field l "fname=")]
                         (str dir "/" file " " (if form "form" "fn") " " nm
                              (if (> arm 0) (str " " arm (if fname (str " " fname) "")) "")))))))
               (lines text)))))

(defn- pad19 [n] (let [s (str n)] (str (subs "0000000000000000000" (min 19 (count s))) s)))

(defn boot-rows
  "the boot rows of the records at dirs of an entry map, records ordered as vs-boot's write_manifest orders them
   within one source (the record's `order`, absent = last; then its name), each record's modules in line order"
  [ents dirs]
  (let [rs (keep (fn [d] (when-let [t (get ents (str d "/record"))]
                           [(str (or (some (fn [l] (when (str/starts-with? l "order ") (pad19 (parse-long (subs l 6))))) (lines t))
                                     "9999999999999999999")   ; no `order`: last, as write_manifest's LONG_MAX
                                 " " (or (record-name t) d))
                            d t]))
                 dirs)]
    (vec (mapcat (fn [[_ d t]] (record-boot-rows d t)) (sort-by first rs)))))

(defn record-dirs
  "the record directories (records/<ns>/<name>) of an entry map's `record` entries, in key order"
  [ents]
  (vec (sort (keep (fn [k] (when (and (str/starts-with? k "records/") (str/ends-with? k "/record"))
                             (subs k 0 (- (count k) 7))))
                   (keys ents)))))

(defn base-manifest
  "a base image's boot manifest text: the rows of every record whose `source` is one of boot-sources"
  [ents]
  (let [src? (fn [d] (some (fn [l] (and (str/starts-with? l "source ") (contains? boot-sources (subs l 7))))
                           (lines (get ents (str d "/record")))))
        rows (boot-rows ents (filter src? (record-dirs ents)))]
    (if (seq rows) (str (str/join "\n" rows) "\n") "")))

;; ── the capability table for host-bound names (PLAN §11.3)───────────────────────────────────────────────────────────
;; THE table is vs.toolchain.caps (type-system unit 4, step 1): `caps/label-of` answers a name's labels from the rows
;; derived from the kernel ports, the js/ arms and the vs.cap protocol methods, and `caps/unknown-host-name?` is true
;; for a name under a strict host prefix (System/ Thread/ wasi/ mmap/) that no table holds: UNKNOWN, refused, never
;; passed. The hand lists that stood here (host-names, host-prefixes ["System/" "wasi/"], js-effects) missed slurp,
;; spit, sleep, Thread/sleep, wasi/pread!, wasi/fd-ready?, every mmap/ name and stdout through vs.core/rt-write, and
;; named seven the kernel does not export; a record naming one of the missed names passed unchecked.

(def dynamic-names
  "names that reach any Var by a runtime string (G5): a record naming one must belong to a :dynamic library"
  #{"resolve" "ns-resolve" "requiring-resolve" "find-var" "intern" "eval" "load-string" "alter-var-root"
    "vs.core/resolve" "vs.core/ns-resolve" "vs.core/requiring-resolve" "vs.core/find-var" "vs.core/intern"
    "vs.core/eval" "vs.core/load-string" "vs.core/alter-var-root"})

(defn- module-caps
  "caps a record module's import section proves, every import through build-proof's classify-import: the record ABI's
   own modules (l u r h k env, build-proof's link-modules) prove nothing; a wasi or vs.host import is proven; an unknown
   one is refused"
  [rec-name file bs]
  (let [m (wasm/parse-imports bs)]
    (reduce (fn [acc imp]
              (let [s (:bytes m)
                    module (vs.core/byte-subs s (first (:module imp)) (second (:module imp)))
                    name (vs.core/byte-subs s (first (:name imp)) (second (:name imp)))]
                (let [c (proof/classify-import module name (:kind imp))]
                  (when (= :unknown (:class c))
                    (fail :release/cap-unknown (str "CAP REFUSED: record " rec-name " (" file ") imports " module "/" name
                                                    ", which no capability table names") {:record rec-name :import (str module "/" name)}))
                  (into acc (:caps c)))))
            #{} (:imports m))))

;; ── which leaves a record's code uses as a NAME (2026-12-16) ─────────────────────────────────────────────────────────
;; A leaf is an interned text the module imports as an i32 global `l.<text>`; a string constant and the name of a call
;; are the same leaf, on the same `leaf <role> <n> "<text>"` line. What tells them apart is the code: a call-direct
;; import takes its name LAST, (a0 … an-1, name) (docs/dynamic-link-abi.md §3), so a leaf whose global.get is the
;; instruction right before a `call` of u.d<n> is a name the record reaches, and a leaf only ever pushed as an argument
;; is data. MEASURED 2026-12-16: task-loop! pushes its boxed ms, then `global.get 21` (Thread/sleep), then `call u.d1`;
;; vs.macros/-m08-missing-var? pushes `local.get 0`, `global.get 13` ("sleep"), `global.get 1` (vs.macros/-strict-eq),
;; then `call u.d2`: "sleep" is the second argument of -strict-eq, a text it compares.

(def call-direct-imports
  "the function imports whose last operand is the name of the callee: u.d0 … u.d8 (THE LINK's name-last members)"
  #{"d0" "d1" "d2" "d3" "d4" "d5" "d6" "d7" "d8"})

(def name-free-modules
  "import modules whose functions read no name: r (boxing) and k (the kernel's collection ops)"
  #{"r" "k"})

(defn- import-kinds
  "[func-kinds global-texts] of a parsed module: func-kinds an int array, function import index -> 1 call-direct,
   0 name-free, 2 any other (a host leg, a trampoline, a method call, an import the reading does not know); global-texts
   a map global import index -> its text when the global is a leaf (module l)"
  [m]
  (let [s (:bytes m) fk (int-array (max 1 (:nimp m)))]
    (loop [xs (:imports m) f 0 g 0 texts {}]
      (if (empty? xs)
        [fk texts]
        (let [x (first xs) mo (subs s (first (:module x)) (second (:module x))) nm (subs s (first (:name x)) (second (:name x)))]
          (cond (= 0 (:kind x))
                (do (aset fk f (cond (and (= mo "u") (contains? call-direct-imports nm)) 1
                                     (contains? name-free-modules mo) 0
                                     :else 2))
                    (recur (rest xs) (+ f 1) g texts))
                (= 3 (:kind x)) (recur (rest xs) f (+ g 1) (if (= mo "l") (assoc texts g nm) texts))
                :else (recur (rest xs) f g texts)))))))

(defn- resolves-text?
  "true for a callee that reads a text argument as a name at run time: a by-name kernel row
   (vs.toolchain.caps/kernel-by-name-rows) or a dynamic name (G5)"
  [nm]
  (or (contains? caps/kernel-by-name-rows nm) (contains? dynamic-names nm)))

(defn leaf-name-uses
  "the leaf texts module bytes bs use as a NAME: each leaf whose global.get is the last operand of a call of a
   call-direct import (u.d<n>). nil when the module cannot be read that exactly, so its every leaf stays a name: it does
   not parse, or a walk meets an opcode the decoder does not carry; it calls (or takes a ref.func of) an import other
   than r.*, k.* and u.d<n>; a call-direct's last operand is not a leaf's global.get; or a call-direct names a callee
   that resolves a text argument (`resolves-text?`)"
  [bs]
  (let [m (try (wasm/parse bs) (catch Exception e nil))]
    (when (some? m)
      (let [s (:bytes m) [fk texts] (import-kinds m) nimp (:nimp m)]
        (loop [f nimp names #{}]
          (if (>= f (+ nimp (:ndef m)))
            names
            (let [e (wasm/body-end m f)
                  r (loop [p (wasm/code-start m f) prev -1 names names]
                      (if (>= p e)
                        names
                        (let [op (.charCodeAt s p)]
                          (cond
                            (or (= op 0x10) (= op 0x12) (= op 0xd2))
                            (let [x (wasm/uleb s (+ p 1)) q (wasm/leb-end s (+ p 1))]
                              (if (>= x nimp)
                                (recur q -1 names)
                                (let [k (aget fk x)]
                                  (cond (= k 0) (if (= op 0xd2) nil (recur q -1 names))
                                        (and (= k 1) (not= op 0xd2) (contains? texts prev))
                                        (let [t (get texts prev)]
                                          (if (resolves-text? t) nil (recur q -1 (conj names t))))
                                        :else nil))))
                            (= op 0x23)
                            (recur (wasm/leb-end s (+ p 1)) (wasm/uleb s (+ p 1)) names)
                            :else
                            (let [q (wasm/instr-end s p)] (if (< q 0) nil (recur q -1 names)))))))]
              (if (nil? r) nil (recur (+ f 1) r)))))))))

(defn- reads-as-name?
  "true for a leaf text the reading must place: a host-bound name, a dynamic name, or a name under a strict host prefix"
  [n]
  (or (caps/unknown-host-name? n) (contains? dynamic-names n) (some? (caps/label-of n))))

(defn record-names
  "the leaf names record r reaches: its leaves (record-leaves), less a host-bound, dynamic or strict-prefixed text that
   its modules push only as data (`leaf-name-uses`). Every leaf stays when the record carries no module or any module
   cannot be read exactly"
  [r]
  (let [lv (record-leaves (:record r))]
    (if (or (empty? (:modules r)) (not (some reads-as-name? lv)))
      lv
      (let [uses (map (fn [[_ bs]] (leaf-name-uses bs)) (:modules r))]
        (if (some nil? uses)
          lv
          (let [named (reduce into #{} uses)]
            (filterv (fn [l] (or (not (reads-as-name? l)) (contains? named l))) lv)))))))

(defn direct-caps
  "{:caps #{…} :cons #{…} :via {cap name} :dynamic? bool :dynamic-name <the first> :dynamic-names #{…}} of one record
   from its leaves (those its code uses as names: record-names), deps and module imports. :caps holds the registry
   capabilities, :cons the constraint labels (vs.toolchain.caps/constraint-labels: a ceiling may exclude them; no
   library caps file does today, so the verdict does not read them)"
  [rec-name r]
  (let [names (distinct (concat (record-names r) (:deps r)))
        hit (reduce (fn [acc n]
                      (if (caps/unknown-host-name? n)
                        (fail :release/cap-unknown (str "CAP REFUSED: record " rec-name " names host-bound " n
                                                        ", which the host-name table does not map (unknown = refused)")
                              {:record rec-name :name n})
                        (let [acc (reduce (fn [a c]
                                            (if (string? c)
                                              (-> a (update :caps conj c) (update :via (fn [v] (if (contains? v c) v (assoc v c n)))))
                                              (update a :cons conj c)))
                                          acc (caps/label-of n))]
                          (if (contains? dynamic-names n)
                            (-> acc (assoc :dynamic? true)
                                (update :dynamic-name (fn [d] (or d n)))
                                (update :dynamic-names conj n))
                            acc))))
                    {:caps #{} :cons #{} :via {} :dynamic? false :dynamic-names #{}} names)
        mods (reduce (fn [a [f bs]] (into a (module-caps rec-name f bs))) #{} (:modules r))]
    (-> hit
        (update :caps into mods)
        (update :via (fn [v] (reduce (fn [v c] (if (contains? v c) v (assoc v c "(module import)"))) v mods))))))

;; ── libraries ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn library-of
  "the library owning namespace ns in bundle: vs.toolchain.caps/library-of, the one rule the records check shares"
  [bundle ns]
  (caps/library-of bundle ns))

(defn bundle-sha [bundle] (sha/hex (render bundle)))

(defn lib-shas [bundle] (into {} (map (fn [[lib m]] [lib (sha/hex (render m))]) bundle)))

(def lib-name-re #"[a-z][a-z0-9_-]*/[A-Za-z0-9_.-]+")

(defn check-bundle!
  "every library names namespaces, a set of registry capabilities and a boolean :dynamic — and carries its REVIEW
   (G4/G5, release/g4-caps 2026-12-13): a <group>/<lib> name; :review {cap reason} naming exactly its :caps (a
   capability with no reason is not a budget); no :bootstrapped mark (the census-grandfathered set is not a budget);
   :dynamic true only with a :dynamic-why reason; :static-reach {record {:names #{dynamic name…} :targets #{Var…}
   :why reason}} for a record of a non-dynamic library that names a dynamic name with a constant argument or as data
   (verdict holds the record to it, and adds the reach of each target that is a record of the image); a :dynamic
   library's :dynamic-records {record reason} (or :all) — the records that may name a dynamic name; and no namespace
   owned by two libraries"
  [bundle]
  (doseq [[lib m] bundle]
    (when-not (and (string? lib) (re-matches lib-name-re lib) (= lib (:library m)))
      (fail :release/caps-file (str "caps " lib ": the library name is not <group>/<lib> (or not its :library)") {:library lib}))
    (when (contains? m :bootstrapped)
      (fail :release/caps-file (str "caps " lib ": :bootstrapped — a census-grandfathered set, not a reviewed budget") {:library lib}))
    (when-not (and (set? (:namespaces m)) (seq (:namespaces m))) (fail :release/caps-file (str "caps " lib ": :namespaces is not a non-empty set") {:library lib}))
    (when-not (set? (:caps m)) (fail :release/caps-file (str "caps " lib ": :caps is not a set") {:library lib}))
    (doseq [c (:caps m)]
      (when-not (contains? cap/capabilities c)
        (fail :release/caps-file (str "caps " lib ": " c " is not a registry capability (vs.cap/capabilities)") {:library lib :capability c})))
    (when-not (contains? #{true false} (:dynamic m)) (fail :release/caps-file (str "caps " lib ": :dynamic is not true/false") {:library lib}))
    (let [rv (:review m)]
      (when-not (and (map? rv) (= (set (keys rv)) (set (:caps m))) (every? (fn [x] (and (string? x) (seq x))) (vals rv)))
        (fail :release/caps-file (str "caps " lib ": :review does not give a reason for exactly its :caps") {:library lib})))
    (when (and (:dynamic m) (not (and (string? (:dynamic-why m)) (seq (:dynamic-why m)))))
      (fail :release/caps-file (str "caps " lib ": :dynamic true with no :dynamic-why") {:library lib}))
    (when (and (:dynamic m) (not (or (= :all (:dynamic-records m))
                                     (and (map? (:dynamic-records m)) (seq (:dynamic-records m))
                                          (every? (fn [[r w]] (and (string? r) (string? w) (seq w))) (:dynamic-records m))))))
      (fail :release/caps-file (str "caps " lib ": :dynamic true needs :dynamic-records {record reason} (or :all)") {:library lib}))
    (when (and (not (:dynamic m)) (contains? m :dynamic-records))
      (fail :release/caps-file (str "caps " lib ": :dynamic-records on a library that is not :dynamic") {:library lib}))
    (let [sr (:static-reach m)]
      (when (some? sr)
        (when (:dynamic m) (fail :release/caps-file (str "caps " lib ": :static-reach on a :dynamic library") {:library lib}))
        (when-not (map? sr) (fail :release/caps-file (str "caps " lib ": :static-reach is not a map") {:library lib}))
        (doseq [[r x] sr]
          (when-not (and (string? r) (set? (:names x)) (seq (:names x)) (every? (fn [n] (contains? dynamic-names n)) (:names x))
                         (set? (:targets x)) (string? (:why x)) (seq (:why x)))
            (fail :release/caps-file (str "caps " lib ": :static-reach " r " is not {:names #{dynamic name…} :targets #{…} :why reason}")
                  {:library lib :record r}))))))
  (let [owners (reduce (fn [m [lib x]] (reduce (fn [m n] (update m n (fnil conj []) lib)) m (:namespaces x))) {} bundle)]
    (doseq [[n libs] owners]
      (when (> (count libs) 1)
        (fail :release/caps-file (str "caps: namespace " n " is owned by " (str/join " and " (sort libs))) {:namespace n}))))
  bundle)

;; ── reach and the verdict (PLAN §11.3) ───────────────────────────────────────────────────────────────────────────────

(defn- resolve-callee
  "the record name a deps line names in the image: as written, else under vs.core/"
  [recs n]
  (cond (contains? recs n) n
        (contains? recs (str "vs.core/" n)) (str "vs.core/" n)
        :else nil))

(def dispatch-callees
  "records an edge INTO which reach does not follow: the runtime's function-value dispatchers. prog-h-hof-apply calls the
   function VALUE a program handed it (a watch fn, a swap! fn, a map fn); that value is named by the record that passes
   it, so its caps are the passer's own reach (its deps name it), and the dispatcher's own closure (every fn a generic
   apply can spread an argument through: cons, seq, the file-backed lazy text) is not a cap of every caller of swap!.
   MEASURED 2026-12-13 on land-next's 22,436 records: swap! -> ... -> notify-w -> prog-h-hof-apply -> prog--cons ->
   prog--seq -> materialise-text! -> wasi/path-read was on 764 of the 1,215 CAP REFUSED paths and on the cons ->
   materialise-text! reach that cohost-release saw on G4."
  #{"vs.core/prog-h-hof-apply"})

(def dispatch-edges
  "[caller callee] edges reach does not follow: realizing a lazy value another record made. prog-h-lzitems realizes a
   seq's lazy items; one item may be a deferred text (materialise-text!, a file read). The deferred text was made by a
   record that names the file (file-range, deferred-text, line-view: each keeps its own reach), so the realization is not
   a cap of every seq caller. 792 of the 1,215 paths crossed it."
  #{["vs.core/prog-h-lzitems" "vs.core/materialise-text!"]})

(defn- followed?
  "true when reach follows the edge caller -> callee (both resolved record names)"
  [caller callee]
  (not (or (contains? dispatch-callees callee) (contains? dispatch-edges [caller callee]))))

(def expander-namespaces
  "namespaces of the language's macro expanders -> why. A record's deps are its compile's dependencies (records.vs
   writes its Y rows there, so an expander edit re-stales the record), not its calls: a dep in one of these namespaces
   that the record's leaves do not name and its inline rows do not list is an expander the record was COMPILED with. It
   ran in the compiler; what it expanded to is the record's own code, whose names are the record's leaves and deps. So
   reach does not follow that edge. A record that calls an expander when it runs (the analyzer's eval) names it in a
   leaf, and that edge is followed. MEASURED 2026-12-16 on ts/unit-4 5e4fe638d57's 23,438 records: 17,006 deps edges
   into vs.macros that no leaf or inline row names (vs.macros/defn-core 11,330), and the coordinator's path (b),
   eve.deftype-proto.alloc/ctx-domain-bytes -> vs.macros/expand-by-name -> vs.macros/when-var-exists-core ->
   vs.macros/-m08-missing-var? -> sleep, crosses one: -m08-missing-var? compares a symbol's name with the text \"sleep\"
   at compile time, and ctx-domain-bytes never calls sleep"
  {"vs.macros" "the expanders analyzer.vs runs on a form: expand-by-name and the *-core fns"})

(defn- expander-dep?
  "true when the deps line d names a definition in one of `expander-namespaces`"
  [d]
  (let [i (str/index-of d "/")]
    (and (some? i) (contains? expander-namespaces (subs d 0 i)))))

(defn- record-calls
  "the names record text calls or inlines: its leaves and its `inline <name>` rows"
  [text]
  (into (set (record-leaves text))
        (keep (fn [l] (when (str/starts-with? l "inline ") (subs l 7))) (lines text))))

(defn- callees-of
  "the resolved callee record names of record n that reach follows: its deps, less an expander it was compiled with
   (`expander-namespaces`)"
  [recs n]
  (let [r (get recs n)
        ds (:deps r)
        calls (when (some expander-dep? ds) (record-calls (:record r)))
        deps (if (nil? calls) ds (remove (fn [d] (and (expander-dep? d) (not (contains? calls d)))) ds))]
    (filter (fn [c] (followed? n c)) (keep (fn [c] (resolve-callee recs c)) deps))))

(defn- closure-of
  "every record name reachable from `names` through deps in recs"
  [recs names]
  (loop [todo (vec names) seen (set names)]
    (if (empty? todo) seen
        (let [n (peek todo)
              up (remove seen (callees-of recs n))]
          (recur (into (pop todo) up) (into seen up))))))

(defn reach
  "{record {:caps #{…} :path {cap [rec … host-name]} :dynamic? :dynamic-name}} for the records in `names` over the
   image `recs` (the post-chain image: a redefined callee is seen as redefined). A fixed point over the callee closure:
   caps(n) = direct(n) ∪ caps(every callee); cycles converge; each cap keeps the first path that reached it.
   A WORKLIST, not sweeps: a record whose caps grew re-queues its callers, so each edge is re-read only when its callee
   changed (MEASURED 2026-12-07, release 0.9.5.5 on the box: the sweeps cost ~15 s a delta over ~9,400 records).
   `direct` (optional) is an atom {record direct-caps} shared across calls over images that differ only in the records
   its owner dropped from it (verify-release: across the chain's deltas)."
  ([recs names] (reach recs names (atom {})))
  ([recs names direct]
   (let [sub (closure-of recs names)
         dc (fn [n] (or (get @direct n) (let [d (direct-caps n (get recs n))] (swap! direct assoc n d) d)))
         callees (into {} (map (fn [n] [n (vec (distinct (remove (fn [c] (= c n)) (callees-of recs n))))]) sub))
         callers (reduce (fn [m [n cs]] (reduce (fn [m c] (update m c (fnil conj []) n)) m cs)) {} callees)
         start (into {} (map (fn [n] (let [d (dc n)] [n {:caps (:caps d) :path (into {} (map (fn [[c via]] [c [n via]]) (:via d)))}])) sub))
         final (loop [st start todo (vec sub) queued (set sub)]
                 (if (empty? todo)
                   st
                   (let [n (peek todo) todo (pop todo) queued (disj queued n)
                         cur (get st n)
                         nxt (reduce (fn [a cn]
                                       (let [sc (get st cn)]
                                         (reduce (fn [a c] (if (contains? (:caps a) c) a
                                                               (-> a (update :caps conj c) (assoc-in [:path c] (vec (cons n (get-in sc [:path c])))))))
                                                 a (:caps sc))))
                                     cur (get callees n))]
                     (if (= (count (:caps nxt)) (count (:caps cur)))
                       (recur st todo queued)
                       (let [up (remove queued (get callers n))]
                         (recur (assoc st n nxt) (into todo up) (into queued up)))))))]
     (into {} (map (fn [n] (let [d (dc n)]
                             [n (assoc (get final n) :dynamic? (:dynamic? d) :dynamic-name (:dynamic-name d) :dynamic-names (:dynamic-names d))]))
                   names)))))

(defn reverse-closure
  "every record of recs whose callee closure contains one of `touched` (the touched records included)"
  [recs touched]
  (let [rdeps (reduce (fn [m [n r]] (reduce (fn [m cn] (update m cn (fnil conj #{}) n)) m (callees-of recs n)))
                      {} recs)]
    (loop [todo (vec touched) seen (set touched)]
      (if (empty? todo) seen
          (let [n (peek todo) up (remove seen (get rdeps n))]
            (recur (into (pop todo) up) (into seen up)))))))

(defn- record-findings
  "[[message data] …] of record n judged against its library's caps in bundle, given rs (reach's answer over the image):
   the first is what verdict refuses with. Empty when the record's reach is within its library's caps."
  [bundle rs n & [target-reach]]
  (let [lib (library-of bundle (record-ns n))
        m (get bundle lib)
        r (get rs n)
        sr (get-in m [:static-reach (record-key n)])]
    (cond
      (nil? lib)
      [[(str "CAP REFUSED: record " n ": its namespace " (record-ns n) " is owned by no library in the caps set") {:record n}]]
      :else
      (vec (concat
            ;; G5: a non-dynamic library's record may name only the dynamic names its :static-reach lists
            (when (and (:dynamic? r) (not (:dynamic m)))
              (let [uncovered (sort (remove (fn [d] (contains? (:names sr) d)) (or (:dynamic-names r) #{(:dynamic-name r)})))]
                (when (seq uncovered)
                  [[(str "CAP REFUSED: record " n " (library " lib ") names " (first uncovered)
                         ", a dynamic Var reach, and " lib " is not :dynamic" (if sr " (its :static-reach does not name it)" ""))
                    {:record n :library lib}]])))
            ;; … and a dynamic library's record only when its :dynamic-records lists it (or is :all)
            (when (and (:dynamic? r) (:dynamic m) (map? (:dynamic-records m)) (not (contains? (:dynamic-records m) (record-key n))))
              [[(str "CAP REFUSED: record " n " (library " lib ") names " (:dynamic-name r)
                     ", a dynamic Var reach, and is not one of " lib "'s :dynamic-records")
                {:record n :library lib}]])
            ;; a :static-reach record reaches its :targets too (a constant (resolve 'x/y) is a call of x/y): each target that
            ;; is a record of the image is held to the record's library (one absent from the image resolves to nil)
            (when (and sr (:dynamic? r) (seq (:targets sr)) target-reach)
              (let [trs (target-reach (sort (:targets sr)))]
                (for [[t tr] (sort-by first trs) c (sort (:caps tr)) :when (not (contains? (:caps m) c))]
                  [(str "CAP REFUSED: record " n " (library " lib ") reaches " c " outside its caps; path "
                        (str/join " -> " (cons n (get-in tr [:path c]))))
                   {:record n :library lib :capability c}])))
            (keep (fn [c]
                    (when-not (contains? (:caps m) c)
                      [(str "CAP REFUSED: record " n " (library " lib ") reaches " c " outside its caps; path "
                            (str/join " -> " (get-in r [:path c])))
                       {:record n :library lib :capability c :path (get-in r [:path c])}]))
                  (sort (:caps r))))))))

(defn- target-reach-of
  "{target reach} of the :static-reach targets that are records of recs (resolve-callee), over recs"
  [recs direct]
  (fn [targets]
    (let [ts (vec (distinct (keep (fn [t] (resolve-callee recs t)) targets)))]
      (if (seq ts) (reach recs ts direct) {}))))

(defn verdict
  "check every record in `names` against its library's caps in bundle; returns {:ok true :checked n :reach {rec caps}}
   or throws :release/cap-refused naming the record, the library, the capability and the call path"
  ([bundle recs names] (verdict bundle recs names (atom {})))
  ([bundle recs names direct]
   (let [rs (reach recs names direct)]
     (doseq [n (sort names)]
       (when-let [[msg data] (first (record-findings bundle rs n (target-reach-of recs direct)))]
         (fail :release/cap-refused msg data)))
     ;; U4 2.10 (written 2026-12-18, NOT BUILT, NOT TESTED): a record that carries a caps line is held to it
     ;; (vs.toolchain.caps/check-held-rows!, which throws check-rows!'s refusal); an image with none — every release
     ;; cut before the records were re-minted — is proven by name alone, as above
     (caps/check-held-rows! recs bundle names)
     {:ok true :checked (count names) :reach (into {} (map (fn [n] [n (into #{} (:caps (get rs n)))]) names))})))

(defn records-findings
  "THE RECORD PROOF over a tree's records (the tree gates' records mode; `release check --caps`): `ents` is the
   {entry bytes} map of <tree>/records/** (entries named records/<ns>/<def>/<file>), `bundle` the caps set. Every
   finding, not the first only: {:checked n :red [line …]}. A record whose own reading is refused (an import no
   capability table names, a host-bound name the host-name table does not map) is a finding and is left out of the
   reach; every other record is judged by `verdict`'s rules (library owns its namespace, :dynamic, reach ⊆ caps),
   its reach taken over the records that read."
  [bundle ents]
  (let [recs (image-records ents)
        direct (atom {})
        refused (atom [])
        ok (into {} (keep (fn [[n r]]
                            (try (swap! direct assoc n (direct-caps n r)) [n r]
                                 (catch Exception e (swap! refused conj (ex-message e)) nil)))
                          recs))
        rs (reach ok (keys ok) direct)
        ;; U4 2.10 (written 2026-12-18, NOT BUILT, NOT TESTED): the caps lines the tree's records carry, held to what
        ;; they recompute to (vs.toolchain.caps/check-held-rows!); its first refusal is one finding (it stops there)
        rows (try (caps/check-held-rows! ok bundle) nil (catch Exception e (ex-message e)))]
    {:checked (count recs)
     :red (vec (concat (sort @refused)
                       (mapcat (fn [n] (map first (record-findings bundle rs n (target-reach-of ok direct)))) (sort (keys ok)))
                       (if (nil? rows) [] [rows])))}))

(defn records-digest
  "the content digest of a records tree's entry map {entry bytes}: sha256 over its sorted `<entry> <sha256 of the bytes>`
   lines (a renamed, added, removed or edited file moves it)"
  [ents]
  (sha/hex (str/join "\n" (map (fn [k] (str k " " (sha/hex (get ents k)))) (sort (keys ents))))))

(defn caps-verdict-key
  "the cache key of a record proof: sha256 over the proof's DEFINITION digest (its sources' content, the caller's),
   the records' content digest and the caps bundle's sha. Keyed by definition and content, never by expression text"
  [def-digest ents bundle]
  (sha/hex (str "vs-caps-verdict 1\n" def-digest "\n" (records-digest ents) "\n" (bundle-sha bundle) "\n")))

(defn records-findings-cached
  "records-findings behind a cache: (cache-get key) answers the stored result or nil, (cache-put! key result) stores
   one; only a clean result (no finding) is stored, so a red tree is re-proven every time. Returns the result with
   :key and :hit (true when the proof was not re-run)"
  [cache-get cache-put! def-digest bundle ents]
  (let [k (caps-verdict-key def-digest ents bundle)
        hit (cache-get k)]
    (if hit
      (assoc hit :key k :hit true)
      (let [f (records-findings bundle ents)]
        (when (empty? (:red f)) (cache-put! k {:checked (:checked f) :red []}))
        (assoc f :key k :hit false)))))

(defn restamp-caps
  "the manifest m moved to the caps bundle at a cut: :caps re-stamped ({:bundle :libs}) and one :cap-changes row per
   library whose caps entry is new or moved, :at the version `at` (PLAN §11.3: a caps.edn never moves silently). A
   moved library's caps file must name :by and :why (a caps change is a reviewed edit); a library dropped from the
   bundle is refused. A new library's row carries :added, its caps. Unmoved caps: m as it was."
  [m bundle at]
  (let [old (get-in m [:caps :libs] {})
        new (lib-shas bundle)
        moved (sort (filter (fn [lib] (not= (get old lib) (get new lib))) (keys new)))
        gone (sort (remove (fn [lib] (contains? new lib)) (keys old)))
        ;; G4 (2026-12-13): the census bootstrap named each library by its one namespace; a library the bundle drops is
        ;; FOLDED, not removed, when a library of the new bundle owns that namespace (the <group>/<lib> regroup). Any
        ;; other drop is refused. A folded library gets a :to nil row naming its new owner, under the owner's :by/:why.
        owner (fn [lib] (library-of bundle lib))
        lost (filter (fn [lib] (nil? (owner lib))) gone)]
    (when (seq lost)
      (fail :release/caps-file (str "REFUSED: release/caps dropped " (str/join ", " lost) " (a library's caps are narrowed, never removed)") {:libraries (vec lost)}))
    (if (and (empty? moved) (empty? gone))
      m
      (let [rows (mapv (fn [lib]
                         (let [c (get bundle lib)]
                           (when-not (and (string? (:by c)) (seq (:by c)) (string? (:why c)) (seq (:why c)))
                             (fail :release/caps-file (str "REFUSED: release/caps " lib " moved and its caps file names no :by and :why"
                                                           " (a caps change is a reviewed edit)") {:library lib}))
                           (merge {:at at :library lib :from (get old lib) :to (get new lib) :by (:by c) :why (:why c)}
                                  (if (contains? old lib) {} {:added (:caps c)}))))
                       moved)
            folded (mapv (fn [lib] (let [o (owner lib) c (get bundle o)]
                                     {:at at :library lib :from (get old lib) :to nil :folded-into o :by (:by c) :why (:why c)}))
                         gone)
            rows (into rows folded)]
        (-> m
            (assoc :caps {:bundle (bundle-sha bundle) :libs new})
            (update :cap-changes (fn [v] (into (or v []) rows))))))))

;; release caps-change: the caps re-stamp with no records to cut
(defn caps-change
  "release caps-change on manifest m: m re-stamped to the bundle at its own version (restamp-caps, so a moved caps file
   must name :by and :why), as {:manifest m2 :rows <the :cap-changes rows it added>}; refused when release/caps matches
   m's :caps (nothing to record)"
  [m bundle]
  (let [m2 (restamp-caps m bundle (:version m))
        rows (vec (drop (count (:cap-changes m)) (:cap-changes m2)))]
    (when (empty? rows)
      (fail :release/caps-file "REFUSED: release/caps matches RELEASE.edn :caps (no caps change)" {}))
    {:manifest m2 :rows rows}))

(defn- at? [i] (and (some? i) (>= i 0)))

(defn stamp-renamed?
  "a built/ stamp k (records/<ns>/<def>/built/<dep>@<hash>) a tree no longer has was renamed FORWARD: the tree holds a
   stamp of the same definition and dependency under a name seen? (base + chain) never had — a build after the cut
   re-stamped it. A tree behind the release holds the older name instead, which base + chain had. (2026-12-13: the cut
   over main 3298335813 was refused at eve.coll/seq-reduce's expand-by-name@b1d3ed352921, written by chain delta
   ead68c11 of 0.9.5.65, which main re-stamped @38e6ada78bc9 at 9f01ce468bb and @71043b2e8a94 at the collation — the
   eight one-stamp deltas 10 11 16 17 25 27 32 34 had no other entry for the tree to show.)"
  [k tree-keys seen?]
  (let [i (str/index-of k "/built/") j (str/last-index-of k "@")]
    (and (at? i) (at? j) (> j i)
         (let [p (subs k 0 (inc j))]
           (boolean (some (fn [t] (and (not= t k) (str/starts-with? t p) (not (seen? t)))) tree-keys))))))

;; ── deltas, the chain, overlay and refreeze ──────────────────────────────────────────────────────────────────────────

(defn delta-rows [text] (vec (map (fn [l] (str/split l #" ")) (lines text))))

(defn load-delta
  "a delta jar's bytes -> {:sha :ents :im :bytes}; `sha` (optional) its sha256 when the caller has just verified it"
  [bs & [sha]]
  (let [ents (entries bs)] {:sha (or sha (sha/hex bs)) :ents ents :im (jar-image ents) :bytes bs}))

(defn check-chain
  "refuse a broken or colliding chain over base sha; returns {record version-token} after the stack"
  [base ds]
  (loop [i 0 prev base last {} ds (seq ds)]
    (if-not ds
      last
      (let [d (first ds) im (:im d)]
        (when-not (:delta im) (fail :release/chain (str "delta " i " is not a delta jar") {}))
        (when-not (= (:base im) base) (fail :release/chain (str "delta " i " names another base " (sha16 (str (:base im)))) {}))
        (when-not (= (:parent im) prev)
          (fail :release/chain (str "BROKEN CHAIN at delta " i ": its parent " (sha16 (str (:parent im))) " is not the jar below it " (sha16 prev)) {:at i}))
        (doseq [[nm basis] (:touches im)]
          (let [want (get last nm "base")]
            (when-not (= basis want)
              (fail :release/collision (str "COLLISION at delta " i ": record " nm " is edited from " (pr-str basis) " but the stack's version is "
                                            (pr-str want) (if (= want "base") "" " (another delta touched it first: rebase onto it)"))
                    {:at i :record nm}))))
        (recur (inc i) (:sha d) (reduce (fn [m nm] (assoc m nm (sha16 (:sha d)))) last (keys (:touches im))) (next ds))))))

(defn fold
  "base entries with every delta's entries written over them (the delta wins), its `<entry> del …` rows removing
   theirs: the post-chain image as an entry map (META-INF/vs/caps.edn is the base's). Its boot manifest is the base's
   with, per delta in order, every row whose entry the delta wrote or deleted dropped and the boot rows of the records
   the delta wrote appended (boot-rows: their modules, fn/form, arm and fname, read from the records themselves) — so a
   fresh boot of the folded image loads each changed definition once, its new body, named. A row naming no `.wasm`
   entry is no module and is dropped (the fold before 2026-12-07 appended a row for every entry a delta wrote, its
   record, deps and stamps included, all as `fn`, none with an arm)."
  [base-ents ds]
  (if (empty? ds)
    base-ents
    (let [row-entry (fn [l] (let [i (str/index-of l " ")] (if i (subs l 0 i) l)))
          step (fn [[m rows] d]
                 (let [writes (into #{} (remove meta-entry? (keys (:ents d))))
                       ;; a `del` row removes its entry (a harvest that renames a built/ stamp deletes the old one)
                       dels (into #{} (keep (fn [[p k]] (when (= k "del") p)) (delta-rows (or (get (:ents d) meta-delta) ""))))
                       m (reduce dissoc (reduce (fn [m nm] (assoc m nm (get (:ents d) nm))) m writes) dels)
                       rdirs (record-dirs (:ents d))
                       rset (into #{} rdirs)
                       ;; a row is superseded when the delta wrote or deleted its entry, or wrote its record
                       gone (fn [l] (let [e (row-entry l) i (str/last-index-of e "/")]
                                      (or (contains? writes e) (contains? dels e) (and i (contains? rset (subs e 0 i))))))]
                   [m (into (vec (remove gone rows)) (boot-rows (:ents d) rdirs))]))
          [ents rows] (reduce step
                              [base-ents (vec (filter (fn [l] (str/ends-with? (row-entry l) ".wasm"))
                                                      (lines (get base-ents meta-manifest))))]
                              ds)]
      (assoc ents meta-manifest (if (seq rows) (str (str/join "\n" rows) "\n") "")))))

(defn- delta-touches
  "{record basis} of a delta's rows; refuses a record with two bases, and a record of another library without an owner
   grant (a delta may only redefine its own library's Vars)"
  [library owner-grants bundle rows]
  (let [touches (reduce (fn [m [_ _ nm basis]]
                          (when (and (contains? m nm) (not= (get m nm) basis)) (fail :release/delta (str "record " nm " has two bases in one delta") {}))
                          (assoc m nm basis)) {} rows)
        grants (set owner-grants)]
    (doseq [nm (keys touches)]
      (let [lib (library-of bundle (record-ns nm))]
        (when-not (or (= lib library) (contains? grants lib))
          (fail :release/cap-refused (str "CAP REFUSED: the delta for " library " redefines " nm " of library " (pr-str lib)
                                          " with no owner grant (a delta may only redefine its own library's Vars)") {:record nm :library lib}))))
    touches))

(defn- delta-mtext [rows] (str (str/join "\n" (map (fn [r] (str/join " " r)) rows)) "\n"))

(defn- delta-jar
  "a delta jar's bytes: its entries, its delta.manifest and the caps entry carrying the verdict v"
  [{:keys [base parent library owner-grants ents touches mtext v bundle cap-changes]}]
  (let [caps (jar/caps-bytes (assoc (jar/caps-manifest "image:delta" "vs.image" {:vs (reduce into #{} (vals (:reach v)))})
                                    :image {:delta true :base base :parent parent :library library :owner-grants (into #{} owner-grants)
                                            :cap-changes (or cap-changes #{})
                                            :files (count ents) :touches touches
                                            :reach (into {} (filter (fn [[n _]] (contains? touches n)) (:reach v)))
                                            :cap-verdict {:ok true :checked (:checked v) :against (bundle-sha bundle)}}))]
    (jar/zip-store (map (fn [[n bs]] {:name n :bytes bs}) (assoc ents meta-caps caps meta-delta mtext)))))

(defn delta-widenings
  "U4 2.10 (G6): [[record cap published-row] …], one for each touched record whose new `caps` line holds a capability
   its published row (the pre-delta image's `caps` line) does not. A record with no `caps` line on either side publishes
   no row here (records minted before unit 4's lines), and is held by the library check alone"
  [before image touches]
  (vec (mapcat (fn [nm]
                 (let [pub (caps/record-row (:record (get before nm)))
                       now (caps/record-row (:record (get image nm)))]
                   (when (and (some? pub) (some? now))
                     (map (fn [c] [nm c (:caps pub)]) (sort (remove (fn [c] (contains? (:caps pub) c)) (:caps now)))))))
               (sort (keys touches)))))

(defn cut-delta
  "a delta jar's bytes over base / parent (shas), for `library`, from {entry bytes} and delta.manifest rows
   [[entry kind name basis]…]; the cap proof runs first over the post-delta image against bundle, and refuses a record
   of another library without an owner grant. A delta whose touched records stay within their published rows (their
   `caps` lines in the image below it) checks only those records; one that widens a record's row is refused unless
   `cap-changes` (a set of record names, written into the delta's :image) names it, and then every record whose
   closure contains a touched one is re-checked (U4 2.10, G6). base-ents and prior are the base's entries and the
   chain below (load-delta maps).
   Second wave (2026-12-18, NOT BUILT, NOT TESTED): a `caps` line is the row the compile held when the definition was
   reached, which can leave out a callee's capability (vs.toolchain.caps, the wiring's rule), so a line that did not
   widen is no proof that the record's reach did not. The reach is read by name on both sides (`reach` over the
   image below and the image with the delta): when a touched record reaches a capability it did not, or is new and
   reaches any, every record whose closure contains a touched one is re-checked, as for a widened line. This adds no
   refusal: a :cap-change row is still asked for a widened line only."
  [{:keys [base parent library owner-grants base-ents prior bundle ents rows cap-changes]}]
  (let [touches (delta-touches library owner-grants bundle rows)
        mtext (delta-mtext rows)
        provisional {:ents (assoc ents meta-delta mtext)}
        before (image-records (fold base-ents (vec prior)))
        image (image-records (fold base-ents (conj (vec prior) provisional)))
        wide (delta-widenings before image touches)
        allowed (set cap-changes)
        grew? (fn []
                (let [ks (vec (filter (fn [n] (contains? image n)) (keys touches)))
                      old (vec (filter (fn [n] (contains? before n)) ks))
                      rb (reach before old)
                      ri (reach image ks)]
                  (boolean (some (fn [n]
                                   (let [now (:caps (get ri n))]
                                     (if (contains? before n)
                                       (some (fn [c] (not (contains? (:caps (get rb n)) c))) now)
                                       (seq now))))
                                 ks))))]
    (doseq [[nm c pub] wide]
      (when-not (contains? allowed nm)
        (fail :release/cap-refused (str "CAP REFUSED: the delta for " library " redefines " nm ", widening its published row "
                                        (pr-str (into (sorted-set) pub)) " by " c "; a :cap-change row is required")
              {:record nm :capability c :library library})))
    (let [v (verdict bundle image (if (or (seq wide) (grew?)) (reverse-closure image (keys touches)) (keys touches)))]
      (delta-jar {:base base :parent parent :library library :owner-grants owner-grants :ents ents :touches touches
                  :mtext mtext :v v :bundle bundle :cap-changes (into (sorted-set) (map first wide))}))))

(defn refreeze
  "the next base: base + chain folded into one ZIP64 jar, re-proven whole against bundle. Returns {:bytes :verdict}"
  [base-ents base ds bundle]
  (check-chain base ds)
  (let [ents (fold base-ents ds)
        recs (image-records ents)
        v (verdict bundle recs (keys recs))
        m (get ents meta-manifest)
        caps (jar/caps-bytes (assoc (jar/caps-manifest "image:core" "vs.image" {:vs (reduce into #{} (vals (:reach v)))})
                                    :image {:manifest meta-manifest :records (count recs)
                                            :refrozen {:from base :deltas (mapv :sha ds)}
                                            :cap-verdict {:ok true :checked (:checked v) :against (bundle-sha bundle)}}))]
    {:bytes (image-store (assoc ents meta-caps caps)) :verdict v :manifest m}))

(defn same-image?
  "true when two entry maps hold the same non-META entries byte for byte and the same image manifest (refreeze =
   base + chain). Compared key by key: no stripped copy of either map is built (two 110,000-entry copies were part of
   the refreeze that ran the slab out, 2026-12-06)"
  [a b]
  (and (= (count (dissoc a meta-caps)) (count (dissoc b meta-caps)))
       (every? (fn [k] (or (= k meta-caps) (and (contains? b k) (= (get a k) (get b k))))) (keys a))))

;; ── the manifest (release/RELEASE.edn) ───────────────────────────────────────────────────────────────────────────────

(defn- hex64? [s] (and (string? s) (= 64 (count s)) (re-matches #"[0-9a-f]+" s)))

(defn version-of
  "the version a manifest's base and chain spell: the base's a.b.c, or a.b.c.d with d = the chain length"
  [m]
  (let [bv (get-in m [:base :version]) n (count (:chain m))]
    (if (zero? n) bv (str bv "." n))))

(defn next-refreeze-version
  "a.b.c -> a.b.(c+1) (John 2026-12-06 2:11 PM ET: a refreeze bumps the third part)"
  [v]
  (let [p (str/split v #"\.")]
    (str (nth p 0) "." (nth p 1) "." (inc (read-string (nth p 2))))))

(defn check-manifest
  "the structural rules of RELEASE.edn (no fetch): base a.b.c with a sha; :version = version-of; chain rows numbered
   1… with sha256s, each :parent the row below's sha (the base's for d 1) and a recorded :cap-verdict ok; :caps
   names a bundle sha. Returns the manifest or throws :release/manifest."
  [m]
  (let [bad (fn [msg] (fail :release/manifest (str "RELEASE.edn: " msg) {}))
        bv (get-in m [:base :version])]
    (when-not (and (string? bv) (re-matches #"\d+\.\d+\.\d+" bv)) (bad (str "base :version " (pr-str bv) " is not a.b.c")))
    (when-not (hex64? (get-in m [:base :sha256])) (bad "base :sha256 is not 64 hex"))
    (when-not (= (:version m) (version-of m)) (bad (str ":version " (pr-str (:version m)) " is not " (version-of m) " (base + chain length)")))
    (loop [i 0 prev (get-in m [:base :sha256]) rows (:chain m)]
      (when (seq rows)
        (let [r (first rows)]
          (when-not (= (:d r) (inc i)) (bad (str "chain row " i " has :d " (:d r) ", not " (inc i))))
          (when-not (hex64? (:sha256 r)) (bad (str "chain row " (inc i) " :sha256 is not 64 hex")))
          (when-not (= (:parent r) prev) (bad (str "chain row " (inc i) " :parent is not the row below's sha")))
          (when-not (true? (get-in r [:cap-verdict :ok])) (bad (str "chain row " (inc i) " has no ok :cap-verdict")))
          (recur (inc i) (:sha256 r) (rest rows)))))
    (when-not (hex64? (get-in m [:caps :bundle])) (bad ":caps :bundle is not 64 hex"))
    m))

(defn cap-change-refusals
  "libraries whose caps entry sha differs between the installed manifest old and new with no :cap-changes row of
   new for that library :from the old sha :to the new sha (PLAN §11.3: a caps.edn may not move silently). A library
   new since old needs a row :from nil and one old had that new drops a row :to nil (G4, 2026-12-13: a rename
   was a silent move before — the new name was in neither map's intersection). The rows are followed through every
   move in between: a library whose caps moved twice inside one release (nil → a → b) is led from nil to b by its two
   rows (2026-12-14: John's Mac refused 3298335813a → 479f946a426 on 63 grouped libraries each led by such a chain,
   and 44 dropped ones whose :to nil row sat at a chain's end)"
  [old new]
  (let [o (get-in old [:caps :libs] {}) n (get-in new [:caps :libs] {})
        rows (:cap-changes new)
        led? (fn [lib from to]
               (loop [todo [from] seen #{}]
                 (cond (empty? todo) false
                       (= (peek todo) to) true
                       (contains? seen (peek todo)) (recur (pop todo) seen)
                       :else (let [s (peek todo)]
                               (recur (into (pop todo)
                                            (map :to (filter (fn [r] (and (= (:library r) lib) (= (:from r) s))) rows)))
                                      (conj seen s))))))]
    (vec (concat
          (for [[lib s] n
                :when (if (contains? o lib)
                        (and (not= s (get o lib)) (not (led? lib (get o lib) s)))
                        (and (seq o) (not (led? lib nil s))))]
            lib)
          (for [[lib s] o :when (and (not (contains? n lib)) (not (led? lib s nil)))] lib)))))

;; ── a caps change: the reviewed edit and its rows (PLAN §11.3; docs/procedure.md "Caps changes") ───────────────────
;; A library's caps entry moves only by an edit someone reviewed, and the manifest says so: one :cap-changes row per
;; library moved. Until type-system unit 4 nothing wrote that row (`grep cap-changes` found the check and no writer),
;; so no caps file could move and still hydrate.

(defn edit-bundle
  "bundle with `edits` applied: {library {:add {cap reason…} :remove #{cap…} :dynamic bool :namespaces #{ns…}}}, each
   key optional. An edits map is a reviewed list, so a row that does nothing is a stale row and is refused by name: a
   capability outside the registry, an :add the entry already has, a :remove it does not have, a :dynamic it already
   is, or an entry with none of the keys.
   An :add names each capability with its reason, a non-blank string, and the entry's :review keeps it: check-bundle!
   holds every entry to a reason for exactly its :caps (G4/G5, 507c07ab831). A :remove drops the capability and its
   reason. (2026-12-16: :add was a set and wrote no :review, so every widened bundle it made was refused by
   check-bundle! once G4 landed, and release_test.vs walled at its first with-cap-changes.)
   A library the bundle does not hold is created by an edit that names its :namespaces: a non-empty set of namespace
   names that no library lists yet (release.vs refuses a record whose namespace no library owns, so a namespace with
   no caps file needs one). Its :add is its caps and its :review ({} when absent), its :dynamic false when absent; it
   takes no :remove. Without :namespaces such a library is refused, and an existing library's :namespaces do not move
   by an edit."
  [bundle edits]
  (let [bad (fn [lib msg] (fail :release/cap-change (str "caps edit " lib ": " msg) {:library lib}))
        lister (fn [b n] (some (fn [[l x]] (when (contains? (:namespaces x) n) l)) b))
        reason? (fn [r] (and (string? r) (not (str/blank? r))))]
    (reduce (fn [b [lib e]]
              (let [m (get b lib)
                    add (:add e)]
                (when-not (and (map? e) (seq e) (every? (fn [k] (contains? #{:add :remove :dynamic :namespaces} k)) (keys e)))
                  (bad lib (str (pr-str e) " is not a map of :add, :remove, :dynamic, :namespaces")))
                (when (and (contains? e :add) (not (and (map? add) (seq add) (every? reason? (vals add)))))
                  (bad lib (str ":add " (pr-str add) " is not a map of capability to its reason")))
                (doseq [c (concat (keys add) (:remove e))]
                  (when-not (contains? cap/capabilities c) (bad lib (str c " is not a registry capability (vs.cap/capabilities)"))))
                (if (nil? m)
                  (let [nss (:namespaces e)]
                    (when (nil? nss) (bad lib "no such library in the caps bundle (a new library names its :namespaces)"))
                    (when-not (and (set? nss) (seq nss) (every? string? nss))
                      (bad lib (str ":namespaces " (pr-str nss) " is not a non-empty set of namespace names")))
                    (when (contains? e :remove) (bad lib "a new library has no capability to :remove"))
                    (doseq [n (sort nss)]
                      (let [o (lister b n)] (when o (bad lib (str n " is already a namespace of library " o)))))
                    (assoc b lib {:library lib :namespaces nss :caps (set (keys add)) :review (into {} add)
                                  :dynamic (if (contains? e :dynamic) (:dynamic e) false)}))
                  (do
                    (when (contains? e :namespaces) (bad lib "an existing library's :namespaces do not move by a caps edit"))
                    (doseq [c (keys add)] (when (contains? (:caps m) c) (bad lib (str "already has " c))))
                    (doseq [c (:remove e)] (when-not (contains? (:caps m) c) (bad lib (str "does not have " c))))
                    (when (and (contains? e :dynamic) (= (:dynamic e) (:dynamic m))) (bad lib (str ":dynamic is already " (:dynamic m))))
                    (let [caps (reduce disj (into (:caps m) (keys add)) (:remove e))
                          review (reduce dissoc (into (or (:review m) {}) add) (:remove e))
                          m2 (assoc m :caps caps :review review :dynamic (if (contains? e :dynamic) (:dynamic e) (:dynamic m)))]
                      (when (= m2 m) (bad lib "the edit changes nothing"))
                      (assoc b lib m2))))))
            bundle (sort-by first edits))))

(defn cap-change-rows
  "the :cap-changes rows that record a move from bundle `old` to bundle `new`: one per library whose entry differs,
   {:at :library :from <the old entry's sha; nil for a new library> :to <the new entry's sha> :added #{cap…}
   :removed #{cap…} :by :why}, in library order. Refused: a blank :by or :why (the row says who reviewed the edit and
   why), and a library `new` no longer holds (the records it owned would be owned by none)."
  [old new at by why]
  (when (or (str/blank? (str by)) (str/blank? (str why)))
    (fail :release/cap-change "a caps change names who reviewed it and why (:by and :why are blank)" {}))
  (doseq [lib (sort (keys old))]
    (when-not (contains? new lib) (fail :release/cap-change (str "caps change: library " lib " is gone from the bundle") {:library lib})))
  (let [o-shas (lib-shas old) n-shas (lib-shas new)]
    (vec (for [lib (sort (keys new)) :when (not= (get o-shas lib) (get n-shas lib))]
           (let [oc (or (:caps (get old lib)) #{}) nc (:caps (get new lib))]
             {:at at :library lib :from (get o-shas lib) :to (get n-shas lib)
              :added (set (remove (fn [c] (contains? oc c)) nc)) :removed (set (remove (fn [c] (contains? nc c)) oc))
              :by by :why why})))))

(defn with-cap-changes
  "manifest m moved from caps bundle `old` to `new`: :caps re-shaed and the move's rows appended to :cap-changes
   (append-only), :at m's version. `old` must be the bundle m pins, so every row's :from is the sha an installed
   manifest holds and cap-change-refusals finds its way from it."
  [m old new by why]
  (when-not (= (bundle-sha old) (get-in m [:caps :bundle]))
    (fail :release/cap-change (str "caps change: the bundle being left (" (sha16 (bundle-sha old)) ") is not the one RELEASE.edn pins ("
                                   (sha16 (str (get-in m [:caps :bundle]))) ")") {}))
  (check-bundle! new)
  (let [rows (cap-change-rows old new (:version m) by why)]
    (when (empty? rows) (fail :release/cap-change "caps change: no library's caps entry moved" {}))
    (-> m (assoc :caps {:bundle (bundle-sha new) :libs (lib-shas new)})
        (assoc :cap-changes (into (vec (:cap-changes m)) rows)))))

;; ── hydrate / upgrade re-verification (PLAN §3 step 3, §4, §11.3) ────────────────────────────────────────────────────

(defn- delta-dirs
  "[by-dir' touched-dirs] of a delta over an image's entries-by-dir, in fold's order (its writes, then its `del` rows)"
  [bd d]
  (let [[bd t] (reduce (fn [[bd t] [k v]] (if-let [[dd f] (split-path k)] [(update bd dd (fn [x] (assoc (or x {}) f v))) (conj t dd)] [bd t]))
                       [bd #{}] (:ents d))
        dels (keep (fn [[p k]] (when (= k "del") p)) (delta-rows (or (get (:ents d) meta-delta) "")))]
    (reduce (fn [[bd t] k] (if-let [[dd f] (split-path k)] [(update bd dd dissoc f) (conj t dd)] [bd t])) [bd t] dels)))

(defn- delta-records
  "[recs' name-of-dir' changed-names]: the records of the directories a delta touched, re-read from by-dir"
  [recs nod bd touched]
  (reduce (fn [[recs nod ch] dd]
            (let [old (get nod dd)
                  recs (if old (dissoc recs old) recs)
                  ch (if old (conj ch old) ch)
                  r (dir-record dd (get bd dd))]
              (if r
                [(assoc recs (first r) (second r)) (assoc nod dd (first r)) (conj ch (first r))]
                [recs (dissoc nod dd) ch])))
          [recs nod #{}] touched))

(defn cut-chain
  "the deltas of one landing over base + prior, one per [library ents rows] of `groups`, in order, each over the one
   before it — cut-delta's jars, byte for byte, with the image kept incrementally instead of folded whole per delta:
   the base's records read once, each prior delta and each new one re-reading only the directories it touches
   (delta-dirs / delta-records, verify-release's walk), the direct caps memo kept across deltas. MEASURED 2026-12-09,
   the landing over 2566f5e160d (25 libraries): cut-each folding the whole image per library died after four, rc 1
   \"no memory left in the slab\". (emit! library bytes) stores each jar and returns its sha256, the next one's parent."
  [{:keys [base base-ents prior bundle groups emit!]}]
  (let [direct (atom {})
        bd0 (entries-by-dir base-ents)
        recs0 (into {} (keep (fn [[d files]] (dir-record d files)) bd0))
        nod0 (into {} (map (fn [[n r]] [(:dir r) n]) recs0))
        step (fn [[bd recs nod] d]
               (let [[bd t] (delta-dirs bd d)
                     [recs nod ch] (delta-records recs nod bd t)]
                 (swap! direct (fn [x] (apply dissoc x ch)))
                 [bd recs nod]))
        st0 (reduce step [bd0 recs0 nod0] prior)]
    (loop [gs (seq groups) st st0 parent (if (seq prior) (:sha (last prior)) base) n 0]
      (if-not gs n
        (let [[library ents rows] (first gs)
              touches (delta-touches library #{} bundle rows)
              mtext (delta-mtext rows)
              st (step st {:ents (assoc ents meta-delta mtext)})
              recs (second st)
              v (verdict bundle recs (reverse-closure recs (keys touches)) direct)
              h (emit! library (delta-jar {:base base :parent parent :library library :owner-grants #{} :ents ents
                                           :touches touches :mtext mtext :v v :bundle bundle}))]
          (recur (next gs) st h (inc n)))))))

(defn verify-release
  "re-verify a release before `current` moves: the manifest's structure; the base jar's and every delta's sha256
   against the manifest; the chain (parents, collisions); the caps bundle's sha against :caps :bundle and its
   libraries' shas against :caps :libs; and, per delta in order, the cap verdict RECOMPUTED over the image up to it
   (its touched records and every record whose closure contains one) — refusing an unauthorized reach even when the
   delta's own caps.edn claims ok — and equal to the recorded :checked. `installed` is the manifest being left (nil
   on a first hydrate): a library whose caps moved since it with no :cap-changes row is refused. `progress`
   (optional) is called with one line per delta verified.
   The image up to each delta is the one before it with the delta's directories re-read, and a record's direct caps
   are read once for the whole chain unless a delta rewrites it: the same verdicts as reading every image whole —
   MEASURED 2026-12-07 (release 0.9.5.5, the box): image-records ~14 s and direct caps up to ~44 s per delta, so 316 s
   for five deltas, and `bin/vs upgrade` printed nothing meanwhile (John's Mac read it as hung).
   `verified` (optional) {:has? (fn [key]) :put! (fn [key])}: a delta whose chain prefix was verified before under
   this caps bundle (key: sha256 of the bundle sha, the base sha and the delta shas through it) is not recomputed —
   John 2026-12-09, after an upgrade spent 333 s re-verifying five deltas it had verified the day before: \"The idea of
   delta jars is that it only takes minutes.\" Each run still checks every jar's sha, the chain and the bundle.
   `image?` false: the post-chain image is not folded (:image nil) — hydrate, when this chain's layout is already on disk.
   `fetched?` true: the caller read every jar by the manifest's own shas from a sha256-verified source (hydrate: the
   store, verified at the fetch, or this machine's CAS, verified when the blob was put there), so none is hashed here.
   Returns {:version :image <post-chain entries> :checked n :recomputed <records whose caps this run recomputed>}."
  [{:keys [manifest base-bytes delta-bytes bundle installed progress verified image? fetched?]}]
  (let [m (check-manifest manifest)
        bad (fn [kind msg] (fail kind (str "RELEASE REFUSED " (:version m) ": " msg) {}))
        say (fn [line] (when progress (progress line)))
        base (get-in m [:base :sha256])]
    (when-not (or fetched? (= base (sha/hex base-bytes))) (bad :release/sha (str "base jar sha256 " (sha16 (sha/hex base-bytes)) " is not the pinned " (sha16 base))))
    (when-not (= (count delta-bytes) (count (:chain m))) (bad :release/sha (str (count delta-bytes) " delta jars for " (count (:chain m)) " chain rows")))
    (check-bundle! bundle)
    (when-not (= (bundle-sha bundle) (get-in m [:caps :bundle]))
      (bad :release/caps-moved (str "caps bundle sha " (sha16 (bundle-sha bundle)) " is not the manifest's " (sha16 (str (get-in m [:caps :bundle]))))))
    (when-not (= (lib-shas bundle) (get-in m [:caps :libs]))
      (bad :release/caps-moved "a library's caps entry differs from the manifest's :caps :libs"))
    (when installed
      (let [silent (cap-change-refusals installed m)]
        (when (seq silent) (bad :release/caps-moved (str "caps of " (str/join ", " silent) " changed with no :cap-changes row")))))
    (let [t-sha (System/currentTimeMillis)
          ;; the base's entries are read only when something needs them: a delta to re-prove, or the image to lay out
          base-memo (atom nil)
          base-ents (fn [] (or @base-memo (reset! base-memo (entries base-bytes))))
          nd (count (:chain m))
          vkey (fn [i] (sha/hex (str (get-in m [:caps :bundle]) " " base " "
                                     (str/join " " (map :sha256 (take (inc i) (:chain m)))))))
          seen? (fn [i] (boolean (and verified ((:has? verified) (vkey i)))))
          all-seen? (and (pos? nd) (every? seen? (range nd)))
          ;; THE NO-CHANGE HYDRATE: jars fetched by these very shas, a chain of exactly these shas verified before, no
          ;; image wanted — the jars are not parsed again (MEASURED 2026-12-11, the lane box, 0.9.5.65: 3.7 s of 10 s)
          quick? (and fetched? all-seen? (false? image?))
          ds (if quick? [] (mapv (fn [bs row] (load-delta bs (when fetched? (:sha256 row)))) delta-bytes (:chain m)))
          t-chain (System/currentTimeMillis)]
      (when-not quick?
        (doseq [[i [row d]] (map-indexed vector (map vector (:chain m) ds))]
          (when-not (= (:sha256 row) (:sha d)) (bad :release/sha (str "delta " (inc i) " sha256 " (sha16 (:sha d)) " is not the pinned " (sha16 (:sha256 row))))))
        (check-chain base ds))
      (let [t-caps (System/currentTimeMillis)
            direct (atom {})
            recomputed (atom 0)
            checked
            (cond
              ;; a chain of no deltas (a fresh refreeze) has no verdict to recompute: the base's record index is not
              ;; built — MEASURED 2026-12-14 (C's box, 0.9.6, wasmtime) it was 27 s of a 29 s verify that checked nothing
              (zero? nd)
              (do (say "RELEASE verify: no deltas over the base (its verdict was proven whole at the refreeze)") 0)
              quick?
              (do (say (str "RELEASE verify: deltas 1-" nd " verified before under this caps bundle (jars read by their shas, bundle re-checked)"))
                  nil)
              all-seen?
              (do (say (str "RELEASE verify: deltas 1-" nd " verified before under this caps bundle (shas, chain, bundle re-checked)"))
                  (reduce + 0 (map (fn [d] (or (get-in d [:im :cap-verdict :checked]) 0)) ds)))
              :else
            ;; the base's record index, built only on this path: MEASURED 2026-12-11 (the lane box, 0.9.5.65, every delta
            ;; verified before) a hydrate that built it, and the image, with nothing to re-prove spent 44.6 s in verify
            (let [bd0 (entries-by-dir (base-ents))
                  recs0 (into {} (keep (fn [[d files]] (dir-record d files)) bd0))
                  nod0 (into {} (map (fn [[n r]] [(:dir r) n]) recs0))]
            (loop [i 0 bd bd0 recs recs0 nod nod0 acc 0]
              (if (< i nd)
                (let [t0 (System/currentTimeMillis)
                      d (nth ds i)
                      [bd touched] (delta-dirs bd d)
                      [recs nod changed] (delta-records recs nod bd touched)
                      _ (swap! direct (fn [x] (apply dissoc x changed)))
                      rec (get-in d [:im :cap-verdict])]
                  (if (seen? i)
                    (do (say (str "RELEASE verify: delta " (inc i) "/" nd " · verified before"))
                        (recur (inc i) bd recs nod (+ acc (or (:checked rec) 0))))
                    (let [names (reverse-closure recs (keys (:touches (:im d))))
                          v (try (verdict bundle recs names direct)
                                 (catch Exception e (bad :release/cap-refused (str "delta " (inc i) ": " (ex-message e)))))]
                      (when-not (and (true? (:ok rec)) (= (:checked rec) (:checked v)))
                        (bad :release/cap-verdict (str "delta " (inc i) "'s recorded cap verdict " (pr-str rec) " does not recompute (" (:checked v) " checked)")))
                      (when verified ((:put! verified) (vkey i)))
                      (swap! recomputed + (:checked v))
                      (say (str "RELEASE verify: delta " (inc i) "/" nd " · caps re-verified " (:checked v) " records · "
                                (- (System/currentTimeMillis) t0) " ms"))
                      (recur (inc i) bd recs nod (+ acc (:checked v))))))
                acc))))
            t-image (System/currentTimeMillis)
            ;; the post-chain image only when the caller lays it out (hydrate: no layout directory for this chain yet)
            image (when-not (false? image?) (fold (base-ents) ds))
            t-end (System/currentTimeMillis)]
        (say (str "RELEASE verify: jars " (- t-chain t-sha) " ms · chain " (- t-caps t-chain) " ms · caps " (- t-image t-caps)
                  " ms · image " (if image (str (- t-end t-image) " ms") "not needed")))
        {:version (:version m) :image image :checked checked :recomputed @recomputed}))))

;; ── a dependency jar on the consumer's side (G8; PLAN §11.3 "Dependent projects") ────────────────────────────────────
;; A consumer (build-model's jar leaves, build-lock, vs-install) never takes a dependency jar's META-INF/vs/caps.edn as
;; leaf facts: prove-jar re-proves what the jar carries — its records by the record proof above (verdict, the jar's own
;; caps.edn as its one library's caps), its packed legs by the import proof (build-proof/prove-module!) — and refuses a
;; caps.edn that understates the proof, a declared leg nothing in the jar proves, and any entry that is neither a record
;; nor a declared leg. Unknown = refused, never passed (fails closed). The consumer's leaf is the PROVEN set.

(defn- jar-leg-of
  "the leg keyword of a packed leg entry <sister>/<ns>.<sister>.leg (build-jar/leg-entry-name), else nil"
  [nm]
  (let [i (str/index-of nm "/")]
    (when (and i (> i 0) (nil? (str/index-of (subs nm (inc i)) "/")))
      (let [leg (subs nm 0 i)]
        (when (str/ends-with? nm (str "." leg ".leg")) (keyword leg))))))

(defn- wasm-bytes? [bs]
  (and (string? bs) (>= (count bs) 8) (= 0 (.charCodeAt bs 0)) (= "asm" (subs bs 1 4))))

(defn- jar-namespaces
  "the namespaces a jar's caps.edn owns: the keys of its :namespaces map (build-jar/caps-manifest) or the members of a set"
  [m]
  (let [n (:namespaces m)]
    (cond (map? n) (set (map str (keys n)))
          (coll? n) (set (map str n))
          :else #{})))

(defn- budget-of [budget leg]
  (cond (nil? budget) nil
        (map? budget) (set (get budget leg #{}))
        :else (set budget)))

(defn prove-jar
  "re-prove a dependency jar (bytes) before a consumer uses its caps (G8). Its caps.edn must be {:vs/manifest 1 :label
   <label> :caps {<leg> #{…}}}; its records (records/<ns>/<name>/…) are proven by verdict against a one-library bundle
   {label {:namespaces <caps.edn :namespaces> :caps <its :vs set> :dynamic <its :dynamic>}} — an understating caps.edn,
   a record of a namespace the jar does not own, a dynamic reach in a non-:dynamic jar, an unknown host name are each
   refused naming record, capability and path; each packed leg entry must be a wasm module, proven by its imports.
   A declared leg nothing proves, an entry that is neither a record nor a declared leg, and a proven capability the
   caps.edn does not declare are refused. The optional budget (a set, or {leg #{…}}) is the consumer's budget for this
   dependency: a proven capability outside it is refused. Refusals throw :release/jar-refused, message \"JAR REFUSED
   <sha16>: …\". A caps.edn WIDER than the proof is accepted (it is a budget, not a lie; the consumer takes the
   proven set) and reported: one :warnings row per such leg, {:leg :beyond-proof [cap…] :line \"WARN: …\"}.
   Returns {:label :caps {leg #{proven…}} :declared {leg #{…}} :sha256 :reach {record #{…}}
   :cap-verdict {:ok true :records n :modules n} :warnings [row…]}."
  ([jar-bytes] (prove-jar jar-bytes nil))
  ([jar-bytes budget]
   (let [sha (sha/hex jar-bytes)
         refuse (fn [msg data] (fail :release/jar-refused (str "JAR REFUSED " (sha16 sha) ": " msg) (assoc data :sha256 sha)))
         ents (try (entries jar-bytes) (catch Exception e (refuse (str "not a STORE jar (" (ex-message e) ")") {})))
         text (get ents meta-caps)
         _ (when (nil? text) (refuse "it has no META-INF/vs/caps.edn" {}))
         m (try (read-string text) (catch Exception e (refuse "its META-INF/vs/caps.edn does not read" {})))
         _ (when-not (and (map? m) (= 1 (:vs/manifest m)) (string? (:label m)) (map? (:caps m)) (seq (:caps m))
                          (every? (fn [[k v]] (and (keyword? k) (set? v))) (:caps m)))
             (refuse "its caps.edn is not {:vs/manifest 1 :label <label> :caps {<leg> #{…}}}" {}))
         label (:label m)
         declared (into {} (map (fn [[k v]] [k (set v)]) (:caps m)))
         recs (image-records ents)
         rec-dirs (set (map :dir (vals recs)))
         legs (reduce (fn [acc [nm bs]]
                        (cond
                          (meta-entry? nm) acc
                          (str/starts-with? nm "records/")
                          (if (contains? rec-dirs (first (split-path nm)))
                            acc
                            (refuse (str "it carries " nm ", under records/ but in no record's directory: unproven content") {:entry nm}))
                          :else
                          (let [leg (jar-leg-of nm)]
                            (when-not (and leg (contains? declared leg))
                              (refuse (str "it carries " nm ", which is neither a record nor a leg its caps.edn declares: unproven content")
                                      {:entry nm}))
                            (update acc leg (fnil conj []) [nm bs]))))
                      {} (sort-by key ents))
         v (when (seq recs)
             (let [nss (jar-namespaces m)]
               (when-not (contains? declared :vs) (refuse "it carries records and its caps.edn declares no :vs leg" {}))
               (when (empty? nss) (refuse "it carries records and its caps.edn names no :namespaces to own them" {}))
               (try (verdict {label {:library label :namespaces nss :caps (get declared :vs) :dynamic (true? (:dynamic m))}}
                             recs (keys recs))
                    (catch Exception e
                      (refuse (str "the record proof against its own caps.edn: " (ex-message e)) (or (ex-data e) {}))))))
         rec-reach (if v (reduce into #{} (vals (:reach v))) #{})
         mod-caps (into {} (map (fn [[leg rows]]
                                  [leg (reduce (fn [acc [nm bs]]
                                                 (when-not (wasm-bytes? bs)
                                                   (refuse (str "leg entry " nm " is not a wasm module: nothing proves its caps") {:entry nm}))
                                                 (let [p (try (proof/prove-module! bs)
                                                              (catch Exception e (refuse (str "leg entry " nm ": " (ex-message e)) {:entry nm})))]
                                                   (into acc (:proven p))))
                                               #{} rows)])
                                legs))
         proven (into {} (map (fn [leg]
                                (when-not (or (contains? legs leg) (and (= leg :vs) v))
                                  (refuse (str "its caps.edn declares leg " leg " and nothing in the jar proves it (no record, no module)") {:leg leg}))
                                [leg (into (get mod-caps leg #{}) (if (= leg :vs) rec-reach #{}))])
                              (sort (keys declared))))]
     (doseq [[leg s] proven]
       (let [under (sort (remove (get declared leg) s))]
         (when (seq under)
           (refuse (str "CAP REFUSED: its caps.edn understates leg " leg ": the proof reaches " (str/join ", " under)) {:leg leg :capability (first under)})))
       (when-let [bud (budget-of budget leg)]
         (let [over (sort (remove bud s))]
           (when (seq over)
             (refuse (str "CAP REFUSED: " label " leg " leg " reaches " (str/join ", " over) " outside the consumer's budget") {:leg leg :capability (first over)})))))
     {:label label :caps proven :declared declared :sha256 sha :reach (if v (:reach v) {})
      :cap-verdict {:ok true :records (count recs) :modules (reduce + 0 (map count (vals legs)))}
      :warnings (vec (keep (fn [[leg s]]
                             (let [beyond (vec (sort (remove s (get declared leg))))]
                               (when (seq beyond)
                                 {:leg leg :beyond-proof beyond
                                  :line (str "WARN: jar " label " (" (sha16 sha) ") leg " leg " caps.edn declares "
                                             (str/join ", " beyond) " beyond its proof; the consumer takes the proven set")})))
                           proven))})))

(defn prove-lib-jars
  "G8, for vs-install build: re-prove every --lib jar BEFORE the build creates anything. jars is [{:path :bytes}] (bytes
   nil: the jar is unreadable). Returns [{:caps #{every proven cap, all legs} :proof <prove-jar result> :bytes
   :warnings [row…]}] in order; the first refusal throws :release/jar-refused with the message \"<path>: <why>\"
   (a refused jar names itself and the capability), so a caller that proves first creates nothing when one is refused."
  [jars]
  (mapv (fn [{:keys [path bytes]}]
          (when (nil? bytes) (fail :release/jar-refused (str "no library jar " path) {:path path}))
          (let [pf (try (prove-jar bytes)
                        (catch Exception e (fail :release/jar-refused (str path ": " (ex-message e)) (assoc (or (ex-data e) {}) :path path))))]
            {:bytes bytes :proof pf :warnings (:warnings pf)
             :caps (into #{} (mapcat identity (vals (:caps pf))))}))
        jars))

(defn lock-jar-proofs
  "G8, for the tools that verify a consumer lock (build-lock verify, check-build-lock): {label proof-or-{:error
   msg}} for every jar leaf of lock, each re-proven by prove-jar from the bytes (read-jar <its :resolved :jar
   path>) — under the consumer's budget for its label when config (bazel.vs.edn data) has a :targets entry for it
   with :caps. A leaf with no :jar, or whose file read-jar does not find (nil), is left out, so verify-lock reports
   it as not re-proven. nil when the lock has no jar leaf."
  [lock config read-jar]
  (let [labels (model/jar-leaf-labels lock)
        budget (fn [label] (some (fn [t] (when (= label (:label t)) (:caps t))) (:targets config)))]
    (when (seq labels)
      (into {} (keep (fn [label]
                       (let [p (get-in lock [:resolved label :jar])
                             bs (when (string? p) (read-jar p))]
                         (when bs
                           [label (try (prove-jar bs (budget label))
                                       (catch Exception e {:error (ex-message e)}))])))
                     (sort labels))))))

(defn proof-warning-lines
  "the WARN lines of every proof in a {label proof} map (lock-jar-proofs), sorted by label"
  [proofs]
  (vec (mapcat (fn [[_ p]] (map :line (:warnings p))) (sort-by key (or proofs {})))))
