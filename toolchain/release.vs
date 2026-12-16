(ns vs.tool.release
  "release — the records-image release model's verbs (docs/release-model-PLAN.md; the library is
   vs.toolchain.release). Run compiled, `/` preopened as `/`, paths absolute:

     census <tree> <out.edn>          every record under <tree>/records: its reach (PLAN §11.3), summed per namespace
                                      -> {ns {:caps #{…} :dynamic bool :records n}} plus :refused rows; prints counts
     census-image <tree> <store> <out.edn>   the same census over the pinned release's post-chain image (base + chain
                                      from the store): what ships, the set the caps review is held to
     bootstrap-caps <tree>            the census written as <tree>/release/caps/<ns>.caps.edn, one library per namespace
                                      (refused when any record names an unknown host function); before the first base
     check <tree> [--caps]            <tree>/release/RELEASE.edn's rules (no fetch) and the caps bundle
                                      (<tree>/release/caps/<group>/<lib>.caps.edn) against its :caps shas; prints RELEASE-CHECK: OK.
                                      --caps adds the record proof over <tree>/records/** (every record's reach against
                                      its library's caps, every finding listed; PLAN §11.3 Layer 2R) — scripts/check-tier1.
                                      A clean verdict is kept in <tree>/build/release-caps/<key>.edn (gitignored), the key
                                      sha256(the proof's sources · the records' content digest · the caps bundle sha):
                                      an unchanged tree reads its records and digests them, and does not re-prove
     caps-change <tree>               release/caps moved with no records to cut: RELEASE.edn :caps re-stamped, a
                                      :cap-changes row per moved library (its caps file's :by/:why) at the pinned version
     caps-change <tree> <store>       the same, after the pinned release's post-chain image is re-proven whole against
                                      release/caps/<group>/<lib>.caps.edn (each a reviewed budget: check-bundle!)
     put <store> <file>               the file into the blob store (file backend: <store>/sha256/<hex>); prints its sha256
     base <tree> <version> <store>    the first base: <tree>/records/** packed as one ZIP64 image jar, re-proven whole
                                      against the caps bundle, put, and RELEASE.edn written (refused when one exists)
     delta <tree> <store> <library> <rows> <entry> <file> [<entry> <file>]…
                                      cut delta d+1 over the manifest's head (cap gate at cut), put, chain row appended
     cut <tree> <store> <library>     the delta the tree implies: every records/** entry that differs from base + chain,
                                      each row's basis the delta that last touched its record (the swarm's verb)
     cut-each <tree> <store>          one delta per library, in library order, in this one process (a small landing)
     cut-plan <tree> <store>          a cut's phase 1: <tree>/build/release-cut-plan/ (groups, rows, entry shas);
                                      prints RELEASE cut-plan <groups> …
     cut-group <tree> <store> <i>     phase 2: group i alone over the chain as it stands (bin/vs release cut --each runs
                                      cut-plan, then one cut-group process per group: one delta's image each)
     refreeze <tree> <store>          base + chain folded, re-proven, put; RELEASE.edn moves to a.b.(c+1) with an empty
                                      chain and its :refrozen row (the three phases below, in one process)
     refreeze-put <tree> <store>      phase 1: the refrozen jar put; prints RELEASE refreeze-put <sha> <bytes> <checked>
     refreeze-again <tree> <store> <sha>   phase 2: a second refreeze, byte-identical to <sha> or refused
     refreeze-commit <tree> <store> <sha>  phase 3: <sha> is base + chain entry for entry; RELEASE.edn written
                                      (bin/vs release refreeze runs the three phases as three processes: one image each)
     hydrate <tree> <store> <cache>   fetch the manifest's jars into <cache>/cas (sha-verified), re-verify the release
                                      (chain, caps, recomputed verdicts, silent caps moves against <cache>/installed.edn),
                                      lay out <cache>/layout/<base16>-<head16>, then move <cache>/current (tmp + rename)
                                      and write <cache>/installed.edn. Refused: nothing moves. `vs upgrade` runs this.
                                      Also writes <cache>/delta.manifest (vs-boot's rows of the records the chain
                                      cut AFTER the pair, the newest body of each) and <cache>/delta.pair (that pair's
                                      sha256): a launch over that pair loads those rows (vs.main.build/embedder-argv).
     hydrate <tree> <store> <cache> <prebuilt> <host>   the same, and this host's objects of every delta after the
                                      pair (chain rows' :native) laid into <prebuilt>/<key>/<host>/module.so
     native-put <tree> <store> <d> <host> <stage>   the files under <stage> (<key>/<host>/module.so) as one jar,
                                      put, and named on chain row <d> as :native {<host> {:sha256 …}}
     delta-modules <tree> <store> <d> <out>   chain row <d>'s record modules into <out>/<sha256>.wasm, paths printed
     pair <tree> <pair-sha256>        RELEASE.edn :pair {:sha256 … :through <chain length>}: the landing's mark —
                                      deltas 1…through are in that pair (cut from the records it was linked from)
     status <tree> <cache>            pinned vs installed version, one line (bin/vs's notice)

   THE BLOB STORE (John 2026-12-06 2:11 PM ET, D5): fetch / put / has? over a store root. This tool speaks the file
   backend only; toolchain/release-store (bash, a host wrapper) mirrors a file store to and from the artifacts branch
   r8-artifacts/records-image, and a workerd network-atom store can replace that wrapper without touching this file.
   Exit 0 · 1 REFUSED (the reason printed) · 2 usage."
  (:require [clojure.string :as str]
            [vs.toolchain.records :as recs]
            [vs.toolchain.release :as rel]
            [vs.toolchain.sha256 :as sha]))

(defn- now [] (System/currentTimeMillis))

(defn- read-bytes [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))

(defn- must-read [p] (or (read-bytes p) (throw (ex-info (str "cannot read " p) {}))))

(defn- write-bytes! [p s]
  (let [e (wasi/path-write p s 0)]
    (when-not (= e 0) (throw (ex-info (str "cannot write " p " (errno " e ")") {})))))

(defn- parent [p] (subs p 0 (str/last-index-of p "/")))

(defn- replace-bytes!
  "p's content becomes s through p.tmp and a rename — only when it differs: vs.c keys the -e and REPL snapshots by
   delta.forms's mtime, so a hydrate that changes nothing must leave it untouched (a rewrite made the next launch's
   snapshot miss)"
  [p s]
  (when-not (= s (read-bytes p))
    (write-bytes! (str p ".tmp") s)
    (wasi/path-rename (str p ".tmp") p)))

(defn- stat-type [p] (let [r (wasi/path-filestat p)] (if (number? r) nil (.charCodeAt r 16))))

(defn- u64-at [s k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn- list-dir [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (if (= cookie 0) nil acc)
        (let [n (vs.core/byte-count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (vs.core/byte-subs r (+ k 24) (+ k 24 nl))]
                                (recur (+ k 24 nl) (if (or (= nm ".") (= nm "..")) acc (conj acc nm)) (u64-at r k)))))))]
          (if (or (< n 16384) (nil? c)) acc (recur c acc)))))))

(defn- mkdirs! [made d]
  (when-not (or (contains? @made d) (= d ""))
    (mkdirs! made (parent d)) (wasi/path-create-directory d) (swap! made conj d)))

(defn- tree-entries
  "{rel bytes} of every file under <root>/<rel> (recursively)"
  [root rel]
  (let [dir (str root "/" rel)]
    (reduce (fn [acc nm]
              (let [r (str rel "/" nm) t (stat-type (str root "/" r))]
                (cond (= t 3) (merge acc (tree-entries root r))
                      (= t 4) (assoc acc r (must-read (str root "/" r)))
                      :else acc)))
            {} (or (list-dir dir) []))))

;; ── the blob store, file backend ─────────────────────────────────────────────────────────────────────────────────────

(defn- blob-path [store h] (str store "/sha256/" h))

(defn store-has? [store h] (some? (stat-type (blob-path store h))))

(defn store-put! [store bs]
  (let [h (sha/hex bs) p (blob-path store h)]
    (when-not (store-has? store h)
      (mkdirs! (atom #{}) (str store "/sha256"))
      (write-bytes! (str p ".tmp") bs)
      (wasi/path-rename (str p ".tmp") p))
    h))

(defn store-fetch
  "the blob's bytes, sha256-verified (a mismatch is a refusal naming both)"
  [store h]
  (let [bs (read-bytes (blob-path store h))]
    (when (nil? bs) (throw (ex-info (str "REFUSED: blob " (rel/sha16 h) " is not in the store " store) {})))
    (let [got (sha/hex bs)]
      (when-not (= got h) (throw (ex-info (str "REFUSED: blob " (rel/sha16 h) " in " store " has sha256 " (rel/sha16 got)) {}))))
    bs))

;; ── the manifest and the caps bundle in a tree ───────────────────────────────────────────────────────────────────────

(defn- manifest-path [tree] (str tree "/release/RELEASE.edn"))

(defn- read-manifest [tree] (let [t (read-bytes (manifest-path tree))] (when t (read-string t))))

(defn- write-manifest! [tree m]
  (write-bytes! (manifest-path tree)
                (str ";; release/RELEASE.edn — the release this tree pins (docs/release-model-PLAN.md §2). Written by\n"
                     ";; toolchain/release.vs (base / delta / refreeze); never by hand.\n"
                     (rel/render m))))

(defn- read-bundle
  "{lib caps-map} from <tree>/release/caps/<group>/<lib>.caps.edn (PLAN §11.3's layout, G4 2026-12-13): each file one
   library's map, its :library exactly <group>/<lib>. A caps file anywhere else — the flat release/caps/<ns>.caps.edn
   of the census bootstrap, or a deeper one — is refused, not skipped"
  [tree]
  (let [dir (str tree "/release/caps")]
    (into {} (mapcat (fn [g]
                       (let [gd (str dir "/" g) t (stat-type gd)]
                         (cond
                           (= t 3)
                           (keep (fn [nm]
                                   (let [p (str gd "/" nm)]
                                     (cond
                                       (= 3 (stat-type p))
                                       (throw (ex-info (str "REFUSED: release/caps/" g "/" nm " is a directory (the layout is release/caps/<group>/<lib>.caps.edn)") {}))
                                       (str/ends-with? nm ".caps.edn")
                                       (let [m (read-string (must-read p))
                                             want (str g "/" (subs nm 0 (- (count nm) 9)))]
                                         (when-not (= (:library m) want)
                                           (throw (ex-info (str "REFUSED: release/caps/" g "/" nm " names library " (pr-str (:library m)) ", not " want) {})))
                                         [want m])
                                       :else nil)))
                                 (sort (or (list-dir gd) [])))
                           (str/ends-with? g ".caps.edn")
                           (throw (ex-info (str "REFUSED: release/caps/" g " is a flat caps file (the layout is release/caps/<group>/<lib>.caps.edn)") {}))
                           :else [])))
                     (sort (or (list-dir dir) []))))))

(defn- with-caps [m bundle] (assoc m :caps {:bundle (rel/bundle-sha bundle) :libs (rel/lib-shas bundle)}))

;; ── verbs ────────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- census! [tree out & [ents0]]
  (let [t0 (now)
        ents (or ents0 (tree-entries tree "records"))
        t1 (now)
        recs (rel/image-records ents)
        refused (atom [])
        ok (into {} (keep (fn [n] (try (rel/direct-caps n (get recs n)) [n true]
                                       (catch Exception e (swap! refused conj [n (ex-message e)]) nil)))
                          (keys recs)))
        recs-ok (into {} (filter (fn [[n _]] (contains? ok n)) recs))
        t2 (now)
        rs (rel/reach recs-ok (keys recs-ok))
        t3 (now)
        by-ns (reduce (fn [m [n r]]
                        (update m (rel/record-ns n)
                                (fn [x] (let [x (or x {:caps #{} :dynamic false :records 0})]
                                          (-> x (update :caps into (:caps r)) (update :records inc)
                                              (assoc :dynamic (or (:dynamic x) (true? (:dynamic? r)))))))))
                      {} rs)
        ;; the review evidence (G4/G5): per namespace, each cap's first path (records in name order) and every record
        ;; that names a dynamic Var reach with the name it names
        evidence (reduce (fn [m n]
                           (let [r (get rs n) ns (rel/record-ns n)
                                 m (reduce (fn [m c] (if (get-in m [ns :via c]) m (assoc-in m [ns :via c] (get-in r [:path c]))))
                                           m (sort (:caps r)))]
                             (if (:dynamic? r) (update-in m [ns :dynamic-via] (fnil conj []) [n (vec (sort (:dynamic-names r)))]) m)))
                         {} (sort (keys rs)))
        by-ns (if (= out ":bootstrap") by-ns
                  (into {} (map (fn [[ns x]] [ns (merge x (get evidence ns))]) by-ns)))]
    (if (= out ":bootstrap")
      (let [dir (str tree "/release/caps")]
        (when (seq @refused)
          (throw (ex-info (str "REFUSED: " (count @refused) " records name an unknown host function, e.g. " (pr-str (first @refused))) {})))
        (mkdirs! (atom #{}) dir)
        (doseq [[n x] by-ns]
          (write-bytes! (str dir "/" n ".caps.edn")
                        (str ";; release/caps/" n ".caps.edn — library " n "'s capability constraint (docs/release-model-PLAN.md §11).\n"
                             ";; Bootstrapped from the records' census (`release bootstrap-caps`): the namespace's reach at base cut, grandfathered.\n"
                             ";; Widening it is a reviewed edit and a :cap-changes row at the next cut; narrowing is always allowed.\n"
                             (rel/render {:library n :namespaces #{n} :caps (:caps x) :dynamic (:dynamic x)
                                          :bootstrapped "census at base 0.9.4"}) "\n"))))
      (write-bytes! out (rel/render {:namespaces by-ns :refused @refused})))
    (println (str "RELEASE census: " (count ents) " files · " (count recs) " records · " (count by-ns) " namespaces · "
                  (count (filter (fn [[_ x]] (seq (:caps x))) by-ns)) " reach a capability · "
                  (count (filter (fn [[_ x]] (:dynamic x)) by-ns)) " dynamic · refused " (count @refused)
                  " · read " (- t1 t0) " ms · direct " (- t2 t1) " ms · reach " (- t3 t2) " ms"))
    0))

(def ^:private proof-sources
  "the record proof's DEFINITION: the sources whose code decides a verdict (the cache key's first part), and
   toolchain/release.pin, which names the tool that runs. 2026-12-16 (landing #18): without the pin, a stale pinned
   tool wrote its verdict under the key of the tree's newer sources, and the next tool read that entry instead of
   proving (099115d7695's tier 1 passed on such a hit; the new tool reads 12,553 findings); and caps.vs, where the
   host-name labels are decided since unit 4 step 1, was not in the list"
  ["toolchain/release.vs" "src/vs/toolchain/release.vs" "src/vs/toolchain/caps.vs" "src/vs/toolchain/build_proof.vs"
   "src/vs/toolchain/wasm.vs" "src/vs/cap.vs" "toolchain/release.pin"])

(defn- proof-definition
  "sha256 over the proof's sources in <tree> (path, NUL, bytes, each), so an edit to the proof re-runs it"
  [tree]
  (sha/hex (apply str (map (fn [p] (str p "\u0000" (or (read-bytes (str tree "/" p)) "") "\u0000")) proof-sources))))

(defn- check! [tree caps?]
  (let [m (read-manifest tree) bundle (rel/check-bundle! (read-bundle tree))]
    (when (nil? m) (throw (ex-info (str "REFUSED: no " (manifest-path tree)) {})))
    (rel/check-manifest m)
    (when-not (= (:caps m) (:caps (with-caps {} bundle)))
      (throw (ex-info "REFUSED: release/caps/ does not match RELEASE.edn :caps (a caps change needs a cut with a :cap-changes row)" {})))
    (println (str "RELEASE-CHECK: OK " (:version m) " · base " (rel/sha16 (get-in m [:base :sha256])) " · chain "
                  (count (:chain m)) " · caps libraries " (count bundle)))
    (if-not caps?
      0
      (let [t0 (now)
            ents (tree-entries tree "records")
            dir (str tree "/build/release-caps")
            f (when (seq ents)
                (rel/records-findings-cached
                 (fn [k] (when-let [t (read-bytes (str dir "/" k ".edn"))] (read-string t)))
                 (fn [k v] (mkdirs! (atom #{}) dir) (write-bytes! (str dir "/" k ".edn") (str (pr-str v) "
")))
                 (proof-definition tree) bundle ents))
            how (str (if (:hit f) "cached" "proven") " · " (- (now) t0) " ms")]
        (cond
          (nil? f) (do (println "RELEASE-CHECK-CAPS: SKIPPED no records/ in this tree (a sparse checkout proves nothing here)") 0)
          (seq (:red f)) (do (doseq [l (:red f)] (println l))
                             (println (str "RELEASE-CHECK-CAPS: FAILED " (count (:red f)) " finding(s) over " (:checked f) " records · " how))
                             1)
          :else (do (println (str "RELEASE-CHECK-CAPS: OK " (:checked f) " records within their libraries' caps (" (count bundle)
                                  " libraries) · " how " · key " (subs (:key f) 0 16)))
                    0))))))

(defn- caps-change!
  "release/caps moved with no records to cut (a caps file added or edited, its :by and :why naming the review): RELEASE.edn
   :caps re-stamped and one :cap-changes row per moved library, :at the pinned version (rel/restamp-caps; a cut does the
   same on its first delta). Refused when nothing moved; `check --caps` then proves the tree's records against it"
  [tree]
  (let [m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn" {}))))
        bundle (rel/check-bundle! (read-bundle tree))
        {m2 :manifest rows :rows} (rel/caps-change m bundle)]
    (write-manifest! tree (rel/check-manifest m2))
    (println (str "RELEASE caps-change " (:version m2) ": " (count rows) " :cap-changes row(s) · " (str/join ", " (map :library rows))))
    0))

(defn- base! [tree version store]
  (when (read-manifest tree) (throw (ex-info "REFUSED: RELEASE.edn exists; a new base is a refreeze" {})))
  (when-not (re-matches #"\d+\.\d+\.\d+" version) (throw (ex-info (str "REFUSED: base version " version " is not a.b.c") {})))
  (let [t0 (now)
        bundle (rel/check-bundle! (read-bundle tree))
        ents (tree-entries tree "records")
        recs (rel/image-records ents)
        t1 (now)
        v (rel/verdict bundle recs (keys recs))
        t2 (now)
        caps (str (pr-str {:vs/manifest 1 :label "image:core" :image {:records (count recs)
                                                                       :cap-verdict {:ok true :checked (:checked v) :against (rel/bundle-sha bundle)}}}) "\n")
        ;; the boot manifest a fresh boot of the base walks (rel/base-manifest: core.vs's records, the order vs-boot's
        ;; write_manifest prints); a delta's records are added to it by rel/fold
        bs (rel/image-store (assoc ents rel/meta-caps caps rel/meta-manifest (rel/base-manifest ents)))
        t3 (now)
        h (store-put! store bs)
        m (with-caps {:version version :base {:version version :sha256 h :bytes (vs.core/byte-count bs)
                                              :cap-verdict {:ok true :checked (:checked v)}}
                      :chain [] :cap-changes []} bundle)]
    (write-manifest! tree m)
    (println (str "RELEASE base " version ": " (rel/sha16 h) " · " (vs.core/byte-count bs) " bytes · records " (count recs) " · caps checked "
                  (:checked v) " · read " (- t1 t0) " ms · verdict " (- t2 t1) " ms · pack " (- t3 t2) " ms"))
    0))

(defn- chain-of [store m] (mapv (fn [r] (rel/load-delta (store-fetch store (:sha256 r)))) (:chain m)))

(defn- def-dir
  "the definition directory an entry belongs to: records/<ns>/<def> (a built/ stamp, records/<ns>/<def>/built/<stamp>,
   belongs to its definition, not to a directory of its own)"
  [k]
  (let [ps (str/split k #"/")]
    (if (>= (count ps) 4) (str/join "/" (take 3 ps)) (subs k 0 (str/last-index-of k "/")))))

(defn- delta-from-tree
  "the delta an agent's tree implies: every records/** entry whose bytes differ from (or are absent in) base + chain,
   and every entry of base + chain the tree no longer has (a `del` row: a harvest renames built/ stamps), one row per
   entry `<entry> <kind> <record-name> <basis>`, the basis being the sha16 of the delta that last touched the record
   (\"base\" when none) — so a parallel cut that raced this one is refused at the chain check, not merged"
  [tree base base-ents prior]
  (let [cur (rel/fold base-ents prior)
        last-touch (rel/check-chain base prior)
        mine (tree-entries tree "records")
        ;; a record file that differs only in its `minter` line (the builders the provenance rule has seen reproduce it)
        ;; is no change to what the record runs: every landing's builder joins the line of every record it re-mints
        ;; (2026-12-09, the landing over 2566f5e160d: 19,165 of 19,247 record files, 3,291 definitions changed beyond it)
        sans-minter (fn [s] (remove (fn [l] (str/starts-with? l "minter ")) (str/split-lines s)))
        same? (fn [k bs old] (or (= bs old)
                                 (and (some? old) (str/ends-with? k "/record") (= (sans-minter bs) (sans-minter old)))))
        changed (into {} (filter (fn [[k bs]] (not (same? k bs (get cur k)))) mine))
        gone (sort (filter (fn [k] (and (str/starts-with? k "records/") (not (contains? mine k)))) (keys cur)))
        ;; a tree behind the chain (another agent's delta landed after this tree's records were built) would revert it:
        ;; an entry whose bytes are an older version in base + chain is refused, naming the delta that superseded it —
        ;; unless its definition was minted anew: a re-mint can reproduce an older module or position table byte for byte
        ;; (landing over 2566f5e160d, 2026-12-09: vs.core/vs-merge's fn.wasm and pos equal base 0.9.5's under minter
        ;; fcd4192b7ff4b5b6), but its record file names the new mint. A tree behind the chain carries the older record
        ;; file too, so the definition's record decides: new (changed, and no older version) is a re-mint, accepted
        superseded (fn [k bs] ;; the delta whose write superseded these bytes, when they are an older version; else nil
                     (loop [vs (cons [nil (get base-ents k)] (map (fn [d] [d (get (:ents d) k)]) prior)) older nil]
                       (when (seq vs)
                         (let [[d b] (first vs)]
                           (if (and older (some? b)) d
                               (recur (rest vs) (or older (and (some? b) (= b bs)))))))))
        reminted? (fn [k] (let [r (str (def-dir k) "/record") bs (get mine r)]   ; its bytes: a minter-only re-mint counts
                            (and (some? bs) (not= bs (get cur r)) (nil? (superseded r bs)))))
        _ (doseq [[k bs] changed]
            (when-let [d (superseded k bs)]
              (when-not (reminted? k)
                (throw (ex-info (str "REFUSED: " k " in this tree is the version before delta " (rel/sha16 (:sha d))
                                     " — the tree is behind the release; merge and rebuild, then cut") {})))))
        ;; … and a deletion of an entry a delta wrote is refused when the tree shows none of that delta's writes (it never
        ;; had the entry: it is behind, not deleting) — unless the entry is a built/ stamp the tree renamed forward
        ;; (rel/stamp-renamed?: a one-stamp delta has nothing else for a re-stamped tree to show)
        saw? (fn [d] (some (fn [[e bs]] (and (not (str/starts-with? e "META-INF/")) (= (get mine e) bs))) (:ents d)))
        seen? (fn [e] (or (contains? base-ents e) (some (fn [d] (contains? (:ents d) e)) prior)))
        _ (doseq [k gone]
            (let [w (last (filter (fn [d] (contains? (:ents d) k)) prior))]
              (when (and w (not (saw? w)) (not (rel/stamp-renamed? k (keys mine) seen?)))
                (throw (ex-info (str "REFUSED: " k " was written by delta " (rel/sha16 (:sha w)) " and this tree has none of"
                                     " that delta's records — the tree is behind the release; merge and rebuild, then cut") {})))))
        name-of (fn [d] (or (rel/record-name (or (get mine (str d "/record")) (get cur (str d "/record")) ""))
                            (throw (ex-info (str "REFUSED: " d " has no record file naming it") {}))))
        row (fn [k kind] (let [nm (name-of (def-dir k))] [k kind nm (get last-touch nm "base")]))
        rows (vec (concat (for [k (sort (keys changed))] (row k "fn")) (for [k gone] (row k "del"))))]
    (when (empty? rows) (throw (ex-info "REFUSED: no records differ from the pinned release (nothing to cut)" {})))
    {:rows rows :ents changed}))

(defn- delta! [tree store library rows-file pairs]
  (let [m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn (cut a base first)" {}))))
        bundle (rel/check-bundle! (read-bundle tree))
        base (get-in m [:base :sha256])
        base-ents (rel/entries (store-fetch store base))
        prior (chain-of store m)
        parent (if (seq prior) (:sha (last prior)) base)
        from-tree (when (nil? rows-file) (delta-from-tree tree base base-ents prior))
        rows (if from-tree (:rows from-tree) (rel/delta-rows (must-read rows-file)))
        ents (if from-tree (:ents from-tree) (into {} (map (fn [[e f]] [e (must-read f)]) (partition 2 pairs))))
        bs (rel/cut-delta {:base base :parent parent :library library :owner-grants #{} :base-ents base-ents :prior prior
                           :bundle bundle :ents ents :rows rows})
        d (rel/load-delta bs)
        h (store-put! store bs)
        n (inc (count (:chain m)))
        m2 (-> m (update :chain conj {:d n :sha256 h :parent parent :library library :bytes (vs.core/byte-count bs)
                                      :touches (:touches (:im d)) :cap-verdict (:cap-verdict (:im d))})
               (assoc :version (str (get-in m [:base :version]) "." n)))
        m2 (rel/restamp-caps m2 bundle (:version m2))]
    (write-manifest! tree (rel/check-manifest m2))
    (println (str "RELEASE delta " (:version m2) ": " (rel/sha16 h) " · " (vs.core/byte-count bs) " bytes · records " (count (:touches (:im d)))
                  " · caps checked " (get-in d [:im :cap-verdict :checked])))
    0))

(defn- cut-inputs
  "what a cut reads: the manifest, the caps bundle, the base's entries and the chain's deltas"
  [tree store]
  (let [m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn (cut a base first)" {}))))
        base (get-in m [:base :sha256])]
    {:m m :bundle (rel/check-bundle! (read-bundle tree)) :base base :base-ents (rel/entries (store-fetch store base))
     :prior (chain-of store m)}))

(defn- cut-groups
  "the tree's delta (delta-from-tree) partitioned by the library owning each record's namespace, in library order:
   {:ents <the changed entries' bytes> :groups [[library rows] …]}. A record no library owns is refused, naming it."
  [tree {:keys [bundle base base-ents prior]}]
  (let [ft (delta-from-tree tree base base-ents prior)
        lib-of (fn [nm] (or (rel/library-of bundle (rel/record-ns nm))
                            (throw (ex-info (str "REFUSED: record " nm " (namespace " (rel/record-ns nm) ") has no library in release/caps") {}))))
        groups (group-by (fn [[_ _ nm _]] (lib-of nm)) (:rows ft))]
    {:ents (:ents ft) :groups (mapv (fn [lib] [lib (vec (get groups lib))]) (sort (keys groups)))}))

(defn- cut-emit
  "a cut's emit!: the delta jar put, its chain row appended to RELEASE.edn (the caps re-stamp rides the first delta of a
   cut: :caps re-stamped, a :cap-changes row per moved library), one line printed; returns its sha256"
  [tree store base bundle]
  (fn [lib bs]
    (let [m (rel/check-manifest (read-manifest tree))
          parent (if (seq (:chain m)) (:sha256 (last (:chain m))) base)
          d (rel/load-delta bs)
          h (store-put! store bs)
          n (inc (count (:chain m)))
          m2 (-> m (update :chain conj {:d n :sha256 h :parent parent :library lib :bytes (vs.core/byte-count bs)
                                        :touches (:touches (:im d)) :cap-verdict (:cap-verdict (:im d))})
                 (assoc :version (str (get-in m [:base :version]) "." n)))
          m2 (rel/restamp-caps m2 bundle (:version m2))]
      (write-manifest! tree (rel/check-manifest m2))
      (println (str "RELEASE delta " (:version m2) " (" lib "): " (rel/sha16 h) " · " (vs.core/byte-count bs) " bytes · records "
                    (count (:touches (:im d))) " · caps checked " (get-in d [:im :cap-verdict :checked])))
      (flush)
      h)))

(defn- group-ents [ents rows] (into {} (keep (fn [[e _ _ _]] (when-let [b (get ents e)] [e b])) rows))) ; a "del" row carries no bytes

(defn- cut-each!
  "a landing's records over the pinned release, one delta per library, IN ONE PROCESS: the tree's delta partitioned by
   library (cut-groups), cut in library order, each over the one before it — so every delta redefines only its own
   library's Vars, as cut-delta requires (`cut <library>` takes the whole tree's delta for one library and refuses a
   landing that touches several). For a small landing; bin/vs release cut --each runs cut-plan + cut-group instead
   (one process per delta: this verb's one slab ran out after one delta over main's 19,441 records, 2026-12-13)."
  [tree store]
  (let [in (cut-inputs tree store)
        {:keys [ents groups]} (cut-groups tree in)]
    (rel/cut-chain (assoc (select-keys in [:base :base-ents :prior :bundle])
                          :groups (map (fn [[lib rows]] [lib (group-ents ents rows) rows]) groups)
                          :emit! (cut-emit tree store (:base in) (:bundle in))))
    0))

;; THE CUT IN ONE PROCESS PER DELTA (2026-12-13): cut-each over main 3298335813's records — 156 libraries, 27,092
;; entries changed and 18,812 gone over 0.9.5.65 — put its first delta and died, rc 134 "no memory left in the slab"
;; (RSS 2,106,804 kB, 8.5 min, twice): one process held the tree's delta, the base image, the chain and every delta's
;; verdict garbage at once, and a compiled program frees only what an atom's write replaces. So the cut is phases, each
;; its own process (its own slab), as the refreeze is: cut-plan reads the tree once and writes the plan — the groups'
;; rows and each changed entry's sha256, over the chain head it was taken at — and cut-group <i> cuts group i alone over
;; the chain as RELEASE.edn now has it, reading only its own entries' bytes from the tree. A group's peak is the base
;; image, the chain and its own library's delta, the same for any number of groups. The deltas are cut-each's, byte for
;; byte (release_test cut-one-process-per-delta).

(defn- plan-dir [tree] (str tree "/build/release-cut-plan"))

(defn- cut-plan!
  "phase 1 of a cut: the plan written to <tree>/build/release-cut-plan/ — plan.edn (the chain head it is over, the
   groups' libraries) and group-<i>.edn per group (its rows, its entries' sha256s), so a group's process reads its own
   file only; prints RELEASE cut-plan <groups> …"
  [tree store]
  (let [in (cut-inputs tree store)
        {:keys [m base]} in
        {:keys [ents groups]} (cut-groups tree in)
        head (if (seq (:chain m)) (:sha256 (last (:chain m))) base)
        dir (plan-dir tree)]
    (mkdirs! (atom #{}) dir)
    (doseq [[i [lib rows]] (map-indexed vector groups)]
      (write-bytes! (str dir "/group-" i ".edn")
                    (pr-str {:library lib :rows rows
                             :shas (into {} (keep (fn [[e _ _ _]] (when-let [bs (get ents e)] [e (sha/hex bs)])) rows))})))
    (write-bytes! (str dir "/plan.edn") (pr-str {:vs/cut-plan 1 :over head :chain (count (:chain m)) :libraries (mapv first groups)}))
    (println (str "RELEASE cut-plan " (count groups) " · over " (rel/sha16 head) " (chain " (count (:chain m)) ") · rows "
                  (reduce + 0 (map (fn [[_ rows]] (count rows)) groups))))
    0))

(defn- cut-group!
  "phase 2 of a cut, group <i> of the plan: refused unless RELEASE.edn's chain is the plan's head plus groups 0…i-1 (a
   cut moved under it, or a group skipped) and unless each entry's bytes in the tree are the plan's"
  [tree store i-text]
  (let [plan (read-string (or (read-bytes (str (plan-dir tree) "/plan.edn")) (throw (ex-info "REFUSED: no cut plan (run cut-plan first)" {}))))
        i (if (re-matches #"[0-9]+" i-text) (parse-long i-text) (throw (ex-info (str "REFUSED: group " i-text " is not a number") {})))
        _ (when-not (< i (count (:libraries plan))) (throw (ex-info (str "REFUSED: the plan has " (count (:libraries plan)) " groups, not " (inc i)) {})))
        g (read-string (must-read (str (plan-dir tree) "/group-" i ".edn")))
        _ (when-not (= (:library g) (nth (:libraries plan) i)) (throw (ex-info (str "REFUSED: group-" i ".edn is not the plan's group " i) {})))
        in (cut-inputs tree store)
        {:keys [m base]} in
        ch (:chain m)
        at (if (pos? (:chain plan)) (:sha256 (nth ch (dec (:chain plan)) nil)) base)
        _ (when-not (and (= (count ch) (+ (:chain plan) i)) (= at (:over plan)))
            (throw (ex-info (str "REFUSED: RELEASE.edn's chain has " (count ch) " deltas; group " i " of the plan over "
                                 (rel/sha16 (:over plan)) " expects " (+ (:chain plan) i) " (cut-plan again)") {})))
        lib (:library g)
        rows (:rows g)
        ents (into {} (keep (fn [[e kind _ _]]
                              (when (= kind "fn")
                                (let [bs (must-read (str tree "/" e))]
                                  (when-not (= (sha/hex bs) (get (:shas g) e))
                                    (throw (ex-info (str "REFUSED: " e " changed since cut-plan (cut-plan again)") {})))
                                  [e bs])))
                            rows))]
    (rel/cut-chain (assoc (select-keys in [:base :base-ents :prior :bundle])
                          :groups [[lib ents rows]] :emit! (cut-emit tree store base (:bundle in))))
    0))

;; THE REFREEZE IN THREE PHASES, each holding one image (MEASURED 2026-12-06, the 0.9.4 + 0.9.4.1 refreeze of 19,096
;; records: the one-process verb held base, base entries, the first refreeze's jar and verdict, a second refreeze, the
;; jar's entries, a second fold and two stripped copies at once — rc 134 "no memory left in the slab, building a map" on
;; wasmtime (847 s) and on vs-aot (556 s, RSS 2,057,608 kB, the 2 GiB ceiling); both runs had put the same first jar,
;; 503c5facaf94d0e8, and died after it). Each phase reads its inputs itself and returns only shas and counts, so its
;; image is the scope's to toss; bin/vs runs each phase as its own process (its own slab), `refreeze` runs the three in
;; one for a small image.
(defn- refreeze-inputs [tree store]
  (let [m (rel/check-manifest (read-manifest tree))
        bundle (rel/check-bundle! (read-bundle tree))
        base (get-in m [:base :sha256])]
    {:m m :bundle bundle :base base :base-ents (rel/entries (store-fetch store base)) :ds (chain-of store m)}))

(defn- refreeze-put!
  "phase 1: base + chain folded, re-proven whole, put; prints `RELEASE refreeze-put <sha> <bytes> <checked>`"
  [tree store]
  (let [{:keys [bundle base base-ents ds]} (refreeze-inputs tree store)
        r (rel/refreeze base-ents base ds bundle)
        h (store-put! store (:bytes r))]
    (println (str "RELEASE refreeze-put " h " " (vs.core/byte-count (:bytes r)) " " (:checked (:verdict r))))
    h))

(defn- refreeze-again!
  "phase 2: the same refreeze again, its sha against phase 1's (byte-reproducible)"
  [tree store h]
  (let [{:keys [bundle base base-ents ds]} (refreeze-inputs tree store)
        again (sha/hex (:bytes (rel/refreeze base-ents base ds bundle)))]
    (when-not (= h again) (throw (ex-info (str "REFUSED: two refreezes differ (" (rel/sha16 h) " / " (rel/sha16 again) ")") {})))
    (println (str "RELEASE refreeze-again " (rel/sha16 h) " reproducible"))
    0))

(defn- refreeze-commit!
  "phase 3: the put jar (sha-verified from the store) is base + chain entry for entry; RELEASE.edn moves to a.b.(c+1)
   with its :cap-verdict read from the jar's own caps.edn"
  [tree store h]
  (let [{:keys [m bundle base-ents ds]} (refreeze-inputs tree store)
        bs (store-fetch store h)
        ents (rel/entries bs)]
    (when-not (rel/same-image? ents (rel/fold base-ents ds))
      (throw (ex-info "REFUSED: the refrozen jar is not base + chain" {})))
    (let [im (rel/jar-image ents)
          checked (get-in im [:cap-verdict :checked])
          v (rel/next-refreeze-version (get-in m [:base :version]))
          m2 (with-caps {:version v :base {:version v :sha256 h :bytes (vs.core/byte-count bs)
                                           :cap-verdict {:ok true :checked checked}
                                           :refrozen {:from (get-in m [:base :sha256]) :from-version (:version m) :deltas (mapv :sha ds)}}
                         :chain [] :cap-changes (:cap-changes m)} bundle)]
      (when-not (and (get-in im [:cap-verdict :ok]) (number? checked))
        (throw (ex-info (str "REFUSED: jar " (rel/sha16 h) " carries no cap verdict") {})))
      (write-manifest! tree m2)
      (println (str "RELEASE refreeze " (:version m) " -> " v ": " (rel/sha16 h) " · byte-identical to base + " (count ds)
                    " deltas · reproducible · caps checked " checked))
      0)))

(defn- refreeze! [tree store]
  (let [h (refreeze-put! tree store)]
    (refreeze-again! tree store h)
    (refreeze-commit! tree store h)))

(defn- rec-field [t k] (some (fn [l] (when (str/starts-with? l (str k " ")) (subs l (inc (count k))))) (str/split-lines t)))

(defn- ns-opts
  "an ns form's text -> [ns-name [\"a:<alias>=<lib>\" | \"r:<name>=<lib>\" …]] (its :require clauses), or nil"
  [text]
  (let [f (try (read-string text) (catch Exception _ nil))]
    (when (and (seq? f) (= 'ns (first f)) (symbol? (second f)))
      [(str (second f))
       (vec (mapcat (fn [c]
                      (when (and (seq? c) (= :require (first c)))
                        (mapcat (fn [spec]
                                  (when (vector? spec)
                                    (let [lib (str (first spec)) m (apply hash-map (rest spec))]
                                      (concat (when-let [a (get m :as)] [(str "a:" a "=" lib)])
                                              (when (sequential? (get m :refer))
                                                (map (fn [x] (str "r:" x "=" lib)) (get m :refer)))))))
                                (rest c))))
                    (drop 2 f)))])))

(defn- delta-forms
  "THE DELTAS FOR THE EVALUATORS (John 2026-12-09, \"Finish that\"): `vs -e` and the REPL are whole programs that take
   no record module, so what the deltas after the pair changed reaches them as source: each record's newest definition,
   found in this tree's source by its span digest (records.py source_span), headed `;; vs-delta <ns> <name> <kind>
   <opts>` with its namespace's aliases and refers (ns-opts). vs.repl.session/install-deltas! evaluates them before the
   snap points. -> [text written missing]"
  [tree late]
  (let [rmap (reduce (fn [m d] (reduce (fn [m r] (assoc m r (get (:ents d) (str r "/record")))) m (rel/record-dirs (:ents d))))
                     {} late)
        srcs (atom {})
        src-of (fn [s] (or (get @srcs s)
                           (let [t (read-bytes (str tree "/" s))
                                 fs (when t (map-indexed (fn [i [a b]] [i (vs.core/byte-subs t a b)]) (recs/split-forms t)))
                                 v {:by (into {} (map (fn [[i x]] [(sha/hex x) [i x]]) fs))
                                    :ns (some (fn [[_ x]] (when (str/starts-with? x "(ns ") (ns-opts x))) fs)}]
                             (swap! srcs assoc s v) v)))
        found (keep (fn [[_ t]]
                      (let [nm (rec-field t "name") s (rec-field t "source") sp (rec-field t "span")
                            dg (when sp (let [x (subs sp (inc (str/index-of sp ":")))] (subs x 0 (or (str/index-of x " ") (count x)))))
                            kind (let [m (rec-field t "module")] (if m (subs m 0 (or (str/index-of m " ") (count m))) "fn"))]
                        (if-let [v (and nm s dg (src-of s))]
                          (if-let [[i x] (get (:by v) dg)]
                            (let [[nsn opts] (or (:ns v) [(subs nm 0 (or (str/last-index-of nm "/") 0)) []])]
                              {:key [s i] :text (str ";; vs-delta " nsn " " nm " " kind
                                                     (apply str (map (fn [o] (str " " o)) opts)) "\n" x "\n")})
                            {:missing nm})
                          {:missing (or nm "?")})))
                    (filter second rmap))
        ok (sort-by :key (filter :text found))]
    [(apply str (map :text ok)) (count ok) (count (filter :missing found))]))

(defn- hydrate! [tree store cache & [prebuilt host]]
  (let [t0 (now)
        m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn" {}))))
        installed (let [t (read-bytes (str cache "/installed.edn"))] (when t (read-string t)))
        made (atom #{})
        _ (mkdirs! made (str cache "/cas/sha256"))
        cas (str cache "/cas")
        ;; a blob of this machine's CAS was sha256-verified when it was put there (store-put! names it by the hash of
        ;; what it wrote), so a hit is read, not hashed again (MEASURED 2026-12-11, the lane box: re-hashing the 66
        ;; jars, the base's 85 MB among them, was ~2.5 s of a no-change hydrate); a jar from the store is verified
        pull (fn [h] (or (when (store-has? cas h) (read-bytes (blob-path cas h)))
                         (let [bs (store-fetch store h)] (store-put! cas bs) bs)))
        base-bytes (pull (get-in m [:base :sha256]))
        delta-bytes (mapv (fn [r] (pull (:sha256 r))) (:chain m))
        t1 (now)
        _ (when (seq (:chain m))
            (println (str "RELEASE verify: " (count (:chain m)) " deltas over base " (get-in m [:base :version] (:version m))
                          " (a delta verified before on this machine is not recomputed)")) (flush))
        vdir (str cache "/verified")
        head (if (seq (:chain m)) (:sha256 (last (:chain m))) (get-in m [:base :sha256]))
        dir-name (str (rel/sha16 (get-in m [:base :sha256])) "-" (rel/sha16 head))
        dir (str cache "/layout/" dir-name)
        ;; this chain's layout already on disk: verify folds no image (the layout is named by the chain's shas)
        laid? (boolean (stat-type (str dir "/.complete")))
        r (rel/verify-release {:manifest m :base-bytes base-bytes :delta-bytes delta-bytes
                               :bundle (rel/check-bundle! (read-bundle tree)) :installed installed
                               :progress (fn [line] (println line) (flush))
                               :image? (not laid?) :fetched? true
                               :verified {:has? (fn [k] (= "ok\n" (read-bytes (str vdir "/" k))))
                                          :put! (fn [k] (mkdirs! made vdir) (write-bytes! (str vdir "/" k) "ok\n"))}})
        t2 (now)]
    (when-not laid?
      (let [tmp (str dir ".tmp")]
        (doseq [[nm bs] (:image r)]
          (let [f (str tmp "/" nm)] (mkdirs! made (parent f)) (write-bytes! f bs)))
        (write-bytes! (str tmp "/.complete") (str (:version m) "\n"))
        (wasi/path-rename tmp dir)))
    ;; THE DELTA ROWS (John 2026-12-09: "Get incremental jar deltas working again"): the records the chain cut after
    ;; the pair's landing (:pair :through), each record's newest body once, as vs-boot manifest rows with absolute
    ;; paths into the layout; a launch over :pair's sha loads them over the pair. No :pair: none (nothing is known to
    ;; be newer than the pair).
    (let [pr (:pair m)
          ;; only the deltas after the pair are loaded (dropped first: loading one hashes and parses its jar)
          late (if pr (mapv rel/load-delta (drop (or (:through pr) 0) delta-bytes)) [])
          rec-of (fn [row] (let [e (subs row 0 (or (str/index-of row " ") (count row)))]
                             (subs e 0 (or (str/last-index-of e "/") (count e)))))
          ;; a delta's rows replace every earlier row of the records it wrote (a record may have several modules)
          rows (reduce (fn [acc d] (let [rs (mapv (fn [row] [(rec-of row) row]) (rel/boot-rows (:ents d) (rel/record-dirs (:ents d))))
                                         ks (into #{} (map first rs))]
                                     (into (vec (remove (fn [[k _]] (contains? ks k)) acc)) rs)))
                       [] late)
          text (apply str (map (fn [[_ row]] (str dir "/" row "\n")) rows))]
      (replace-bytes! (str cache "/delta.manifest") text)
      (replace-bytes! (str cache "/delta.pair") (str (if pr (:sha256 pr) "") "\n"))
      (println (str "RELEASE delta rows: " (count rows) " (deltas after the pair: " (count late) ")"))
      ;; the same definitions as source for the -e and REPL evaluators (delta-forms; vs.c keys their snapshots by it)
      (let [[ft n miss] (delta-forms tree late)]
        (replace-bytes! (str cache "/delta.forms") ft)
        (println (str "RELEASE delta forms: " n " definitions for the evaluators"
                      (if (pos? miss) (str ", " miss " not found in this tree's sources (the evaluators answer their old bodies)") ""))))
      ;; this host's objects of every delta after the pair, laid into <prebuilt>/<key>/<host>/module.so: a launch loads
      ;; the delta rows and compiles nothing (an object already there is kept: its key is its content)
      (when (and prebuilt host)
        (let [made (atom #{})
              n (reduce (fn [n r]
                          (if-let [h (get-in r [:native host :sha256])]
                            (reduce (fn [n [nm bs]]
                                      (let [f (str prebuilt "/" nm)]
                                        (if (stat-type f) n
                                            (do (mkdirs! made (parent f)) (write-bytes! (str f ".tmp") bs)
                                                (wasi/path-rename (str f ".tmp") f) (inc n)))))
                                    n (rel/entries (pull h)))
                            n))
                        0 (drop (or (:through pr) 0) (:chain m)))]
          (println (str "RELEASE native " host ": " n " objects laid into " prebuilt)))))
    (replace-bytes! (str cache "/current") (str dir-name "\n" (:version m) "\n"))
    ;; installed.edn is the manifest's data — RELEASE.edn without its leading `;;` lines, which is what rel/render
    ;; writes there (vs.c's notice compares the two byte for byte); copied, not rendered again (render: ~2 s of 558 KB)
    (replace-bytes! (str cache "/installed.edn")
                    (let [t (read-bytes (manifest-path tree))]
                      (loop [t t] (if (str/starts-with? t ";;")
                                    (let [i (str/index-of t "\n")] (if i (recur (subs t (inc i))) ""))
                                    t))))
    (println (str "RELEASE hydrate: " (or (:version installed) "none") " -> " (:version m) " · layout " dir-name
                  (if (pos? (:recomputed r 0))
                    (str " · caps re-verified " (:recomputed r) " records")
                    (if (:checked r)
                      (str " · caps verified before (" (:checked r) " records)")
                      " · every delta verified before"))
                  " · fetch " (- t1 t0) " ms · verify " (- t2 t1) " ms · layout " (- (now) t2) " ms"))
    0))

(defn- status! [tree cache]
  (let [m (read-manifest tree) i (let [t (read-bytes (str cache "/installed.edn"))] (when t (read-string t)))]
    (println (cond (nil? m) "RELEASE status: no RELEASE.edn"
                   (nil? i) (str "RELEASE status: " (:version m) " pinned · none installed · `bin/vs upgrade` hydrates it")
                   (= (:version m) (:version i)) (str "RELEASE status: " (:version m) " installed (current)")
                   :else (str "RELEASE status: " (:version m) " pinned · " (:version i) " installed · `bin/vs upgrade` moves up")))
    0))

(defn- native-put!
  "THE DELTA'S NATIVE CODE (John 2026-12-09: release native artifacts for targets incrementally, with the jar deltas):
   every file under <stage> (vs-aot's prebuilt layout, <key>/<host>/module.so) as one STORE jar, put in the store and
   named on chain row <d> as :native {<host> {:sha256 … :bytes …}} — release-store pushes and pulls it with the jars,
   and hydrate lays this host's out into <aot>/prebuilt, where vs-aot finds an object before it would compile one"
  [tree store d host stage]
  (let [m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn" {}))))
        i (dec (parse-long d))
        _ (when-not (< -1 i (count (:chain m))) (throw (ex-info (str "REFUSED: no chain row " d) {})))
        ents (into {} (map (fn [[k v]] [(subs k 1) v]) (tree-entries stage "")))
        _ (when (empty? ents) (throw (ex-info (str "REFUSED: nothing under " stage) {})))
        bs (rel/image-store ents)
        h (store-put! store bs)]
    (write-manifest! tree (assoc-in m [:chain i :native host] {:sha256 h :bytes (vs.core/byte-count bs) :objects (count ents)}))
    (println (str "RELEASE native " host " delta " d ": " (count ents) " objects · " (rel/sha16 h) " · " (vs.core/byte-count bs) " bytes"))
    0))

(defn- delta-modules!
  "chain row <d>'s record modules (every records/**.wasm entry of its jar) written into <out> as <sha256>.wasm, one a
   line printed: the inputs `vs release native` builds"
  [tree store d out]
  (let [m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn" {}))))
        r (nth (:chain m) (dec (parse-long d)) nil)
        _ (when-not r (throw (ex-info (str "REFUSED: no chain row " d) {})))
        ents (:ents (rel/load-delta (store-fetch store (:sha256 r))))
        made (atom #{})]
    (mkdirs! made out)
    (doseq [[nm bs] (sort-by first ents)
            :when (and (str/starts-with? nm "records/") (str/ends-with? nm ".wasm"))]
      (let [f (str out "/" (sha/hex bs) ".wasm")]
        (when-not (stat-type f) (write-bytes! f bs))
        (println f)))
    0))

(defn- pair!
  "the landing's mark: RELEASE.edn :pair {:sha256 <the pair> :through <chain length>} — deltas 1…through were cut from
   the records that pair was linked from, so a launch over it loads only the ones after"
  [tree pair]
  (when-not (re-matches #"[0-9a-f]{64}" pair) (throw (ex-info (str "REFUSED: pair sha " pair " is not 64 hex") {})))
  (let [m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn" {}))))
        n (count (:chain m))]
    (write-manifest! tree (assoc m :pair {:sha256 pair :through n}))
    (println (str "RELEASE pair " (subs pair 0 16) " · through delta " n " (" (:version m) ")"))
    0))

(defn- caps-change-proved!
  "caps-change, with the post-chain image (base + every delta, from the store) re-proven WHOLE against the new bundle
   first: a reviewed regroup or narrowing is recorded only when the release it pins still proves (G4, 2026-12-13). The
   rows are rel/caps-change's (each moved library's caps file names :by and :why; a library folded into the
   <group>/<lib> layout gets a :to nil row naming its new owner). The base and chain are untouched; the version does not move."
  [tree store]
  (let [m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn" {}))))
        bundle (rel/check-bundle! (read-bundle tree))
        {m2 :manifest rows :rows} (rel/caps-change m bundle)
        base (get-in m [:base :sha256])
        t0 (now)
        ds (chain-of store m)
        _ (rel/check-chain base ds)
        recs (rel/image-records (rel/fold (rel/entries (store-fetch store base)) ds))
        v (rel/verdict bundle recs (keys recs))]
    (when (seq (rel/cap-change-refusals m m2))
      (throw (ex-info (str "REFUSED: rows missing for " (str/join ", " (rel/cap-change-refusals m m2))) {})))
    (write-manifest! tree (rel/check-manifest m2))
    (println (str "RELEASE caps-change " (:version m2) ": bundle " (rel/sha16 (get-in m2 [:caps :bundle])) " · libraries " (count bundle)
                  " · rows " (count rows) " · image re-proven " (:checked v) " records · " (- (now) t0) " ms"))
    0))

(defn- census-image!
  "the census of the release the tree pins — base + chain folded from the store, the image that ships — not of the
   tree's records/ (a tree may lead or trail its release); the caps review reads this one"
  [tree store out]
  (let [m (rel/check-manifest (or (read-manifest tree) (throw (ex-info "REFUSED: no RELEASE.edn" {}))))
        base (get-in m [:base :sha256])
        ds (chain-of store m)]
    (rel/check-chain base ds)
    (census! tree out (rel/fold (rel/entries (store-fetch store base)) ds))))

(defn- run [a]
  (let [v (first a) r (vec (rest a))]
    (cond
      (and (= v "census") (= 2 (count r))) (apply census! r)
      (and (= v "census-image") (= 3 (count r))) (apply census-image! r)
      (and (= v "bootstrap-caps") (= 1 (count r))) (census! (r 0) ":bootstrap")
      (and (= v "check") (= 1 (count r))) (check! (r 0) false)
      (and (= v "check") (= 2 (count r)) (= (r 1) "--caps")) (check! (r 0) true)
      (and (= v "caps-change") (= 1 (count r))) (caps-change! (r 0))
      (and (= v "caps-change") (= 2 (count r))) (apply caps-change-proved! r)
      (and (= v "put") (= 2 (count r))) (do (println (store-put! (r 0) (must-read (r 1)))) 0)
      (and (= v "base") (= 3 (count r))) (apply base! r)
      (and (= v "delta") (>= (count r) 6) (even? (count r))) (delta! (r 0) (r 1) (r 2) (r 3) (drop 4 r))
      (and (= v "cut") (= 3 (count r))) (delta! (r 0) (r 1) (r 2) nil [])
      (and (= v "cut-each") (= 2 (count r))) (apply cut-each! r)
      (and (= v "cut-plan") (= 2 (count r))) (apply cut-plan! r)
      (and (= v "cut-group") (= 3 (count r))) (apply cut-group! r)
      (and (= v "refreeze") (= 2 (count r))) (apply refreeze! r)
      (and (= v "refreeze-put") (= 2 (count r))) (do (apply refreeze-put! r) 0)
      (and (= v "refreeze-again") (= 3 (count r))) (apply refreeze-again! r)
      (and (= v "refreeze-commit") (= 3 (count r))) (apply refreeze-commit! r)
      (and (= v "hydrate") (or (= 3 (count r)) (= 5 (count r)))) (apply hydrate! r)
      (and (= v "native-put") (= 5 (count r))) (apply native-put! r)
      (and (= v "delta-modules") (= 4 (count r))) (apply delta-modules! r)
      (and (= v "status") (= 2 (count r))) (apply status! r)
      (and (= v "pair") (= 2 (count r))) (apply pair! r)
      :else (do (println "usage: release census|check [--caps]|put|base|delta|refreeze|hydrate|status … (see the ns doc)") 2))))

(System/exit (try (run (vec *command-line-args*))
                  (catch Exception e (println (str "RELEASE FAIL: " (ex-message e))) 1)))
