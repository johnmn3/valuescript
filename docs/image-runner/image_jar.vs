(ns vs.spike.image-jar
  "image-jar — the image-runner spike's leg 2 (docs/image-runner-REPORT.md §5; operator 2026-12-05 21:55/21:56 ET:
   the image is a JAR, riding the metadata file our jars already carry). Spike code, not landed.
   It reuses vs.toolchain.build-jar (the deterministic STORE zip writer/reader `toolchain/build-jar.vs` packs
   vs_wasm_jars with) and extends its metadata file META-INF/vs/caps.edn with an :image key; nothing new is invented
   in the format. Layout:
     META-INF/vs/caps.edn        the existing metadata file (caps-manifest shape) + :image {:manifest :symtab :records :modules}
     META-INF/vs/image.manifest  vs-boot's manifest text, one module a line `<entry> <fn|form> <name>`, load order
     META-INF/vs/image.symtab    the image's symbol table (the runner's --symtab)
     records/<ns>/<name>/record  each record's own provenance file, as in the tree
     records/<ns>/<name>/*.wasm  each record module, as in the tree (entry name = the tree path)
   Verbs (paths absolute, run with / preopened as /):
     write   <root> <manifest> <symtab> <out.jar> [<image.wasm>]  pack the image (+ the image as the `vs` leg, vs/vs.image.vs.leg, for java -jar) (STORE, sorted, byte-reproducible)
     read    <jar>                                                 central directory walk + every entry's bytes, counted
     verify  <jar>                                                 read + each module's sha256 against its record line
     extract <jar> <dir>                                           every entry written under <dir> (the C runner's stand-in)
     rewrite <jar> <out.jar> <entry> <file> [<entry> <file>]…      replace entries, the whole zip re-packed
     append  <jar> <entry> <file> [<entry> <file>]…                replace entries by appending them + a new central
                                                                   directory (the old bytes stay as dead space)
     pack-tree <root> <list> <out.jar> [<crc-cache>]   every file the list names (paths under <root>) + caps.edn, ZIP64
                                        end records; CRCs reused from <crc-cache> by sha, which is rewritten (unit 11)
     extract-tree <jar> <dir>           every entry of a classic or ZIP64 STORE jar written under <dir>
     delta   <base-sha256> <out.jar> <entry> <file> [<entry> <file>]…   a small jar of only the changed records, its
                                        caps.edn :image {:delta true :base <sha>} naming the frozen base it overlays
     overlay <base-sha256> <delta.jar> <dir>   the delta's entries written over a base laid out at <dir> (the delta
                                        wins); refused when the delta names another base
     delta-chain <base-sha> <parent-sha> <out.jar> <delta.manifest> [<entry> <file>]…   a stacked delta: caps.edn :image {:delta true :base :parent
                                        :touches {record basis}}; delta.manifest rows `<entry> <fn|form> <name> <basis>` ("base" or a version token)
     chain-check <base-sha> <delta.jar>…   the stack in order, refused on a broken parent link or a collision (two deltas touching a
                                        record without the later one's basis naming the earlier one's version); prints OK
     overlay-chain <base-sha> <dir> <delta.jar>…   chain-checked, every entry written over the base laid out at <dir>, the deltas' manifest
                                        rows appended to <dir>/META-INF/vs/image.manifest
     refreeze <base.jar> <base-sha> <out.jar> <delta.jar>…   the same fold into a NEW full jar (the next base): overlay-chain's tree, as a jar
   Each verb prints one result line with its own ms split."
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.sha256 :as sha]))

(b/init-bytes!)

(defn- now [] (System/currentTimeMillis))

(defn- read-bytes [p]
  (let [r (wasi/path-read p)]
    (when (number? r) (throw (ex-info (str "cannot read " p " (errno " r ")") {})))
    r))

(defn- write-bytes! [p s mode]
  (let [e (wasi/path-write p s mode)]
    (when-not (= e 0) (throw (ex-info (str "cannot write " p " (errno " e ")") {})))))

(defn- parent [p] (subs p 0 (str/last-index-of p "/")))

;; ── the manifest: `<path> <fn|form> <name>` lines ─────────────────────────────

(defn- manifest-paths [text]
  (vec (keep (fn [l] (let [i (str/index-of l " ")] (when (and i (> i 0)) (subs l 0 i)))) (str/split-lines text))))

(defn- caps-text [nrec nmod]
  (jar/caps-bytes
   (assoc (jar/caps-manifest "image:core" "vs.image" {:vs #{}})   ;; :caps unproven here: no build-proof run (a java -jar run is refused until it is)
          :image {:manifest "META-INF/vs/image.manifest"
                  :symtab "META-INF/vs/image.symtab"
                  :records nrec
                  :modules nmod})))

(defn- write! [root mf st out & [img]]
  (let [t0 (now)
        mtext (read-bytes mf)
        paths (manifest-paths mtext)
        dirs (vec (distinct (map parent paths)))
        mods (mapv (fn [p] {:name p :bytes (read-bytes (str root "/" p))}) paths)
        recs (mapv (fn [d] {:name (str d "/record") :bytes (read-bytes (str root "/" d "/record"))}) dirs)
        stb (read-bytes st)
        t1 (now)
        zip (jar/zip-store (concat [{:name "META-INF/vs/caps.edn" :bytes (caps-text (count dirs) (count paths))}
                                    {:name "META-INF/vs/image.manifest" :bytes mtext}
                                    {:name "META-INF/vs/image.symtab" :bytes stb}]
                                   (when img [{:name (jar/leg-entry-name :vs "vs.image") :bytes (read-bytes img)}])
                                   recs mods))
        t2 (now)]
    (write-bytes! out zip 0)
    (let [t3 (now)]
      (println (str "IMAGE-JAR write: " out " · entries " (+ (if img 4 3) (count recs) (count mods)) " · records " (count recs)
                    " · modules " (count mods) " · bytes " (vs.core/byte-count zip) " · read " (- t1 t0) " ms · pack " (- t2 t1)
                    " ms · write " (- t3 t2) " ms · total " (- t3 t0) " ms")))))

(defn- read! [p]
  (let [t0 (now)
        bs (read-bytes p)
        t1 (now)
        ents (jar/jar-entries bs)
        caps (read-string (get ents "META-INF/vs/caps.edn"))
        man (manifest-paths (get ents "META-INF/vs/image.manifest"))
        missing (count (remove #(contains? ents %) man))
        t2 (now)]
    (println (str "IMAGE-JAR read: " p " · bytes " (vs.core/byte-count bs) " · entries " (count ents) " · manifest modules "
                  (count man) " · missing " missing " · caps :image " (pr-str (:image caps)) " · file read " (- t1 t0)
                  " ms · central dir + entries " (- t2 t1) " ms · total " (- t2 t0) " ms"))
    ents))

(defn- record-shas
  "module file -> sha256 hex, from a record file's `module <role> <file> sha256:<hex> …` lines"
  [text]
  (into {} (keep (fn [l] (when (str/starts-with? l "module ")
                           (let [w (str/split l #" ")] [(nth w 2) (subs (nth w 3) 7)])))
                 (str/split-lines text))))

(defn- verify! [p]
  (let [t0 (now)
        ents (read! p)
        man (manifest-paths (get ents "META-INF/vs/image.manifest"))
        bad (remove (fn [m] (let [d (parent m)
                                  want (get (record-shas (get ents (str d "/record"))) (subs m (inc (count d))))]
                              (= want (sha/hex (get ents m)))))
                    man)
        t1 (now)]
    (println (str "IMAGE-JAR verify: " (count man) " modules · sha mismatches " (count bad)
                  (if (seq bad) (str " (first " (first bad) ")") "") " · total " (- t1 t0) " ms"))
    (if (seq bad) 1 0)))

(defn- mkdirs! [made d]
  (if (or (contains? @made d) (= d "")) nil
      (do (mkdirs! made (parent d)) (wasi/path-create-directory d) (swap! made conj d))))

(defn- extract! [p dir]
  (let [t0 (now)
        ents (jar/jar-entries (read-bytes p))
        made (atom #{dir})
        t1 (now)]
    (doseq [[n bs] ents]
      (let [f (str dir "/" n)] (mkdirs! made (parent f)) (write-bytes! f bs 0)))
    (let [t2 (now)]
      (println (str "IMAGE-JAR extract: " (count ents) " entries into " dir " · read + walk " (- t1 t0) " ms · write "
                    (- t2 t1) " ms · total " (- t2 t0) " ms")))))

(defn- pairs [args] (mapv vec (partition 2 args)))

(defn- rewrite! [p out args]
  (let [t0 (now)
        ents (jar/jar-entries (read-bytes p))
        ents (reduce (fn [m [n f]] (assoc m n (read-bytes f))) ents (pairs args))
        t1 (now)
        zip (jar/zip-store (map (fn [[n bs]] {:name n :bytes bs}) ents))
        t2 (now)]
    (write-bytes! out zip 0)
    (let [t3 (now)]
      (println (str "IMAGE-JAR rewrite: " (count (pairs args)) " entries replaced · bytes " (vs.core/byte-count zip) " · read + walk "
                    (- t1 t0) " ms · pack " (- t2 t1) " ms · write " (- t3 t2) " ms · total " (- t3 t0) " ms")))))

;; ── append: the zip's own update path (new local entries after the old bytes, then a whole new central directory) ──

(defn- u16 [v] (b/bytes-of-ints [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)]))
(defn- u32 [v] (b/bytes-of-ints [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)
                                 (bit-and (unsigned-bit-shift-right v 16) 255) (bit-and (unsigned-bit-shift-right v 24) 255)]))

(defn- u64-at [s p] (+ (b/u32-at s p) (* 4294967296 (b/u32-at s (+ p 4)))))

(defn- end-of
  "[entries cd-offset zip64?] from jar bytes (no comment): the classic end record, or — when its count reads 65535 —
   the ZIP64 end record its locator names (APPNOTE 4.3.14/4.3.15)"
  [bs]
  (let [n (vs.core/byte-count bs) z64 (= (b/u16-at bs (- n 12)) 65535)]
    (if z64
      (let [zo (u64-at bs (- n 22 20 -8))] [(u64-at bs (+ zo 32)) (u64-at bs (+ zo 48)) true])
      [(b/u16-at bs (- n 12)) (b/u32-at bs (- n 6)) false])))

(defn- cd-rows
  "the central directory's rows as [name raw-row-bytes] in order, from jar bytes (STORE, no comment; classic or ZIP64)"
  [bs]
  (let [[nents cd-off _] (end-of bs)]
    (loop [i 0 p cd-off out []]
      (if (= i nents) out
          (let [nl (b/u16-at bs (+ p 28)) xl (b/u16-at bs (+ p 30)) cl (b/u16-at bs (+ p 32))
                len (+ 46 nl xl cl)]
            (recur (inc i) (+ p len) (conj out [(vs.core/byte-subs bs (+ p 46) (+ p 46 nl)) (vs.core/byte-subs bs p (+ p len))])))))))

(defn- u64 [v] (b/join-bytes [(u32 v) (u32 0)]))

(defn- end-records
  "the end records for a central directory of n rows, cd-len bytes at cd-off: ZIP64 when z64 (or n > 65535)"
  [z64 n cd-len cd-off]
  (if (or z64 (> n 65535))
    (b/join-bytes [(u32 101075792) (u64 44) (u16 45) (u16 45) (u32 0) (u32 0) (u64 n) (u64 n) (u64 cd-len) (u64 cd-off)
                   (u32 117853008) (u32 0) (u64 (+ cd-off cd-len)) (u32 1)
                   (u32 101010256) (u16 0) (u16 0) (u16 65535) (u16 65535) (u32 cd-len) (u32 cd-off) (u16 0)])
    (b/join-bytes [(u32 101010256) (u16 0) (u16 0) (u16 n) (u16 n) (u32 cd-len) (u32 cd-off) (u16 0)])))

(defn- append! [p args]
  (let [t0 (now)
        bs (read-bytes p)
        base (vs.core/byte-count bs)
        rows (cd-rows bs)
        z64 (nth (end-of bs) 2)
        t1 (now)
        news (mapv (fn [[n f]] (let [d (read-bytes f)] {:name n :bytes d :crc (jar/crc32 d)})) (pairs args))
        locals (loop [es news off base out []]
                 (if (empty? es) out
                     (let [e (first es) nm (:name e) d (:bytes e) sz (vs.core/byte-count d)
                           rec (b/join-bytes [(u32 67324752) (u16 20) (u16 0) (u16 0) (u16 0) (u16 0) (u32 (:crc e))
                                              (u32 sz) (u32 sz) (u16 (vs.core/byte-count nm)) (u16 0) nm d])]
                       (recur (rest es) (+ off (vs.core/byte-count rec)) (conj out (assoc e :off off :rec rec))))))
        new-off (+ base (reduce + (map #(vs.core/byte-count (:rec %)) locals)))
        replaced (set (map :name news))
        new-rows (map (fn [e] (let [nm (:name e) sz (vs.core/byte-count (:bytes e))]
                                (b/join-bytes [(u32 33639248) (u16 20) (u16 20) (u16 0) (u16 0) (u16 0) (u16 0)
                                               (u32 (:crc e)) (u32 sz) (u32 sz) (u16 (vs.core/byte-count nm)) (u16 0) (u16 0)
                                               (u16 0) (u16 0) (u32 0) (u32 (:off e)) nm])))
                      locals)
        cd (b/join-bytes (concat (map second (remove #(contains? replaced (first %)) rows)) new-rows))
        nall (+ (count (remove #(contains? replaced (first %)) rows)) (count locals))
        tail (b/join-bytes (concat (map :rec locals)
                                   [cd (end-records z64 nall (vs.core/byte-count cd) new-off)]))
        t2 (now)]
    (write-bytes! p tail 1)
    (let [t3 (now)]
      (println (str "IMAGE-JAR append: " (count news) " entries replaced · appended " (vs.core/byte-count tail) " bytes · file now "
                    (+ base (vs.core/byte-count tail)) " · read + cd " (- t1 t0) " ms · build " (- t2 t1) " ms · write " (- t3 t2)
                    " ms · total " (- t3 t0) " ms")))))


;; ── the whole records tree as one jar: ZIP64 (110,904 files is past a classic zip's 65,535 entries) — build_jar.vs's
;; zip64-store (APPNOTE 4.3.14/4.3.15). THE CRC CACHE (REPORT §11 unit 11): a list line may carry the file's sha —
;; `<path> <sha>`, or `git ls-files -s`'s `<mode> <sha> <stage>\t<path>` as it prints — and pack-tree's optional
;; <crc-cache> holds the record lines `<path> <sha> crc32:<hex>` of the last pack: a file whose sha is unchanged takes
;; its CRC from there (the sorted entries walked beside the cache's rows), the rest are computed, and the cache is
;; rewritten for the next pack when a line would change. The jar's bytes are the uncached pack's either way. ──────

(defn- list-row
  "a list line as {:name :sha}: `<path>`, `<path> <sha>`, or `<mode> <sha> <stage>\t<path>` (git ls-files -s)"
  [l]
  (let [t (str/index-of l "\t")]
    (if (and t (>= t 0))
      (let [s1 (str/index-of l " ") s2 (str/index-of l " " (inc s1))]
        {:name (subs l (inc t)) :sha (subs l (inc s1) (if (and s2 (>= s2 0) (< s2 t)) s2 t))})
      (let [s (str/index-of l " ")]
        (if (and s (>= s 0))
          (let [s2 (str/index-of l " " (inc s))]
            {:name (subs l 0 s) :sha (subs l (inc s) (if (and s2 (>= s2 0)) s2 (count l)))})
          {:name l :sha nil})))))

(defn- pack-tree! [root lst out & [cache-file]]
  (let [t0 (now)
        rows (mapv list-row (remove #(= % "") (str/split-lines (read-bytes lst))))
        ctext (if cache-file (let [r (wasi/path-read cache-file)] (if (number? r) "" r)) "")
        ents (jar/with-crc-text (vec (sort-by :name (mapv (fn [r] (assoc r :bytes (read-bytes (str root "/" (:name r)))))
                                                            rows)))
                                ctext)
        hits (count (filter :crc ents))
        ;; every entry hit its own line and the text is exactly those lines: crc-lines would write it again
        same (and (= hits (count ents)) (= (vs.core/byte-count ctext) (reduce (fn [a e] (+ a (vs.core/byte-count (:name e)) (vs.core/byte-count (:sha e)) 17)) 0 ents)))
        caps (jar/caps-bytes (assoc (jar/caps-manifest "image:records" "vs.image" {:vs #{}})
                                    :image {:tree "records" :files (count rows)}))
        t1 (now)
        ents (if (= hits (count ents)) ents (mapv (fn [e] (if (:crc e) e (assoc e :crc (jar/entry-crc e)))) ents))
        t2 (now)
        zip (jar/zip64-store (cons {:name "META-INF/vs/caps.edn" :bytes caps} ents))
        t3 (now)]
    (write-bytes! out zip 0)
    (when (and cache-file (not same)) (write-bytes! cache-file (jar/crc-lines ents) 0))
    (let [t4 (now)]
      (println (str "IMAGE-JAR pack-tree: " out " · entries " (inc (count ents)) " · bytes " (vs.core/byte-count zip) " · read "
                    (- t1 t0) " ms · crc " (- t2 t1) " ms (" hits " cached) · pack " (- t3 t2) " ms · write "
                    (- t4 t3) " ms" (if (and cache-file same) " (cache unchanged)" "") " · total " (- t4 t0) " ms")))))

(defn- extract-tree! [p dir]
  (let [t0 (now)
        bs (read-bytes p)
        n (vs.core/byte-count bs)
        [nents cd-off z64] (end-of bs)
        made (atom #{dir})
        t1 (now)]
    (loop [i 0 q cd-off]
      (when (< i nents)
        (let [size (b/u32-at bs (+ q 20)) nl (b/u16-at bs (+ q 28)) xl (b/u16-at bs (+ q 30)) cl (b/u16-at bs (+ q 32))
              off (b/u32-at bs (+ q 42)) nam (vs.core/byte-subs bs (+ q 46) (+ q 46 nl))
              data (+ off 30 (b/u16-at bs (+ off 26)) (b/u16-at bs (+ off 28)))
              f (str dir "/" nam)]
          (when (not= (b/u16-at bs (+ q 10)) 0) (throw (ex-info (str nam " is not STORE") {})))
          (mkdirs! made (parent f))
          (write-bytes! f (vs.core/byte-subs bs data (+ data size)) 0)
          (recur (inc i) (+ q 46 nl xl cl)))))
    (let [t2 (now)]
      (println (str "IMAGE-JAR extract-tree: " nents " entries (zip64 " z64 ") into " dir " · read + end records "
                    (- t1 t0) " ms · walk + write " (- t2 t1) " ms · total " (- t2 t0) " ms")))))

(defn- delta! [base out args]
  (let [t0 (now)
        ents (mapv (fn [[n f]] {:name n :bytes (read-bytes f)}) (pairs args))
        caps (jar/caps-bytes (assoc (jar/caps-manifest "image:delta" "vs.image" {:vs #{}})
                                    :image {:delta true :base base :files (count ents)}))
        t1 (now)
        zip (jar/zip-store (cons {:name "META-INF/vs/caps.edn" :bytes caps} ents))
        t2 (now)]
    (write-bytes! out zip 0)
    (let [t3 (now)]
      (println (str "IMAGE-JAR delta: " out " · base " (subs base 0 16) " · entries " (inc (count ents)) " · bytes "
                    (vs.core/byte-count zip) " · read " (- t1 t0) " ms · pack " (- t2 t1) " ms · write " (- t3 t2) " ms · total "
                    (- t3 t0) " ms")))))

(defn- overlay! [base p dir]
  (let [t0 (now)
        ents (jar/jar-entries (read-bytes p))
        caps (get ents "META-INF/vs/caps.edn")]
    (when-not (and caps (str/includes? caps base))
      (throw (ex-info (str p " does not name base " (subs base 0 16)) {})))
    (let [made (atom #{dir}) n (atom 0)]
      (doseq [[nm bs] ents]
        (when-not (= nm "META-INF/vs/caps.edn")
          (let [f (str dir "/" nm)] (mkdirs! made (parent f)) (write-bytes! f bs 0) (swap! n inc))))
      (println (str "IMAGE-JAR overlay: " @n " entries over " dir " · base " (subs base 0 16) " · total " (- (now) t0) " ms")))))


;; ── stacked delta chains (John 11:48 ET): each delta's caps.edn names its base and its PARENT (the sha256 of the jar below
;; it: the base for the first, the previous delta after); each touched record carries the version it was edited from
;; (:touches {<record name> <basis>}: "base", or the first 16 hex of the sha of the delta whose version it was edited
;; from). A chain is refused when a link is broken (:parent is not the jar below) or when two deltas touch the same record
;; without the later one naming the earlier one's version as its basis (a concurrent edit; a rebase onto the earlier
;; version is the same record touched twice on purpose and is allowed). delta.manifest rows: `<entry> <fn|form> <name> <basis>`.
;; `overlay-chain` and `refreeze` both apply a chain through the same fold, so refreeze's jar is the overlay's tree.

(defn- delta-rows [text] (vec (keep (fn [l] (when (seq l) (str/split l #" "))) (str/split-lines text))))

(defn- chain-delta! [base parent out mfile args]
  (let [t0 (now)
        mtext (read-bytes mfile)
        rows (delta-rows mtext)
        touches (reduce (fn [m [_ _ nm basis]]
                          (when (and (contains? m nm) (not= (get m nm) basis))
                            (throw (ex-info (str "record " nm " has two bases in one delta") {})))
                          (assoc m nm basis))
                        {} rows)
        ents (mapv (fn [[n f]] {:name n :bytes (read-bytes f)}) (pairs args))
        caps (jar/caps-bytes (assoc (jar/caps-manifest "image:delta" "vs.image" {:vs #{}})
                                    :image {:delta true :base base :parent parent :files (count ents) :touches touches}))
        zip (jar/zip-store (concat [{:name "META-INF/vs/caps.edn" :bytes caps} {:name "META-INF/vs/delta.manifest" :bytes mtext}] ents))]
    (write-bytes! out zip 0)
    (println (str "IMAGE-JAR delta-chain: " out " · base " (subs base 0 16) " · parent " (subs parent 0 16) " · records " (count touches)
                  " · entries " (+ 2 (count ents)) " · bytes " (vs.core/byte-count zip) " · total " (- (now) t0) " ms"))))

(defn- load-delta [p]
  (let [bs (read-bytes p) ents (jar/jar-entries bs)]
    {:p p :ents ents :im (:image (read-string (get ents "META-INF/vs/caps.edn"))) :sha (sha/hex bs)}))

(defn- check-chain!
  "refuse a broken or colliding chain; returns the :touched map (record -> version token) after the whole stack"
  [base ds]
  (loop [i 0 prev base last {} ds (seq ds)]
    (if-not ds
      last
      (let [d (first ds) im (:im d)]
        (when-not (:delta im) (throw (ex-info (str (:p d) " is not a delta") {})))
        (when-not (= (:base im) base) (throw (ex-info (str "delta " i " (" (:p d) ") names another base " (subs (str (:base im)) 0 16)) {})))
        (when-not (= (:parent im) prev)
          (throw (ex-info (str "BROKEN CHAIN at delta " i ": its parent " (subs (str (:parent im)) 0 16) " is not the jar below it " (subs prev 0 16)) {})))
        (doseq [[nm basis] (:touches im)]
          (let [want (get last nm "base")]
            (when-not (= basis want)
              (throw (ex-info (str "COLLISION at delta " i ": record " nm " is edited from " (pr-str basis) " but the stack's version is "
                                   (pr-str want) (if (= want "base") "" " (another delta touched it first: rebase onto it)")) {})))))
        (recur (inc i) (:sha d)
               (reduce (fn [m nm] (assoc m nm (subs (:sha d) 0 16))) last (keys (:touches im)))
               (next ds))))))

(defn- chain-manifest-lines [ds]
  (vec (mapcat (fn [d] (map (fn [[p k nm]] (str p " " k " " nm)) (delta-rows (get (:ents d) "META-INF/vs/delta.manifest")))) ds)))

(defn- chain-check! [base args]
  (let [t0 (now) ds (mapv load-delta args) t1 (now) touched (check-chain! base ds)]
    (println (str "IMAGE-JAR chain-check: OK · " (count ds) " deltas · " (count touched) " records touched · sha " (- t1 t0) " ms · total " (- (now) t0) " ms"))))

(defn- overlay-chain! [base dir args]
  (let [t0 (now) ds (mapv load-delta args) t1 (now) touched (check-chain! base ds) t2 (now)
        made (atom #{dir}) n (atom 0)]
    (doseq [d ds]
      (doseq [[nm bs] (:ents d)]
        (when-not (or (= nm "META-INF/vs/caps.edn") (= nm "META-INF/vs/delta.manifest"))
          (let [f (str dir "/" nm)] (mkdirs! made (parent f)) (write-bytes! f bs 0) (swap! n inc)))))
    (let [mp (str dir "/META-INF/vs/image.manifest")
          mtext (read-bytes mp)
          merged (str mtext (when-not (str/ends-with? mtext "\n") "\n") (str/join "\n" (chain-manifest-lines ds)) "\n")]
      (write-bytes! mp merged 0)
      (println (str "IMAGE-JAR overlay-chain: " (count ds) " deltas · " @n " entries · " (count touched) " records touched · manifest lines +"
                    (count (chain-manifest-lines ds)) " · read + sha " (- t1 t0) " ms · check " (- t2 t1) " ms · write " (- (now) t2) " ms · total " (- (now) t0) " ms")))))

(defn- refreeze! [base-jar base out args]
  (let [t0 (now) ents (jar/jar-entries (read-bytes base-jar)) ds (mapv load-delta args) t1 (now) touched (check-chain! base ds) t2 (now)
        ents (reduce (fn [m d] (reduce (fn [m [nm bs]] (if (or (= nm "META-INF/vs/caps.edn") (= nm "META-INF/vs/delta.manifest")) m (assoc m nm bs)))
                                       m (:ents d)))
                     ents ds)
        mtext (get ents "META-INF/vs/image.manifest")
        merged (str mtext (when-not (str/ends-with? mtext "\n") "\n") (str/join "\n" (chain-manifest-lines ds)) "\n")
        paths (manifest-paths merged)
        dirs (vec (distinct (map parent paths)))
        caps (jar/caps-bytes (assoc (jar/caps-manifest "image:core" "vs.image" {:vs #{}})
                                    :image {:manifest "META-INF/vs/image.manifest" :symtab "META-INF/vs/image.symtab"
                                            :records (count dirs) :modules (count paths)
                                            :refrozen {:from base :deltas (mapv :sha ds)}}))
        ents (assoc (assoc ents "META-INF/vs/image.manifest" merged) "META-INF/vs/caps.edn" caps)
        t3 (now)
        zip (jar/zip-store (map (fn [[n bs]] {:name n :bytes bs}) ents))
        t4 (now)]
    (write-bytes! out zip 0)
    (println (str "IMAGE-JAR refreeze: " (count ds) " deltas folded · " (count touched) " records touched · entries " (count ents) " · bytes " (vs.core/byte-count zip)
                  " · read base + deltas " (- t1 t0) " ms · check " (- t2 t1) " ms · fold " (- t3 t2) " ms · pack " (- t4 t3) " ms · write "
                  (- (now) t4) " ms · total " (- (now) t0) " ms"))))

(defn- run [a]
  (let [v (first a) r (vec (rest a))]
    (cond
      (and (= v "write") (<= 4 (count r) 5)) (do (apply write! r) 0)
      (and (= v "read") (= 1 (count r))) (do (read! (first r)) 0)
      (and (= v "verify") (= 1 (count r))) (verify! (first r))
      (and (= v "extract") (= 2 (count r))) (do (apply extract! r) 0)
      (and (= v "rewrite") (>= (count r) 4) (even? (count r))) (do (rewrite! (r 0) (r 1) (drop 2 r)) 0)
      (and (= v "append") (>= (count r) 3) (odd? (count r))) (do (append! (r 0) (rest r)) 0)
      (and (= v "pack-tree") (<= 3 (count r) 4)) (do (apply pack-tree! r) 0)
      (and (= v "extract-tree") (= 2 (count r))) (do (apply extract-tree! r) 0)
      (and (= v "delta") (>= (count r) 4) (even? (count r))) (do (delta! (r 0) (r 1) (drop 2 r)) 0)
      (and (= v "overlay") (= 3 (count r))) (do (apply overlay! r) 0)
      (and (= v "delta-chain") (>= (count r) 5) (odd? (count r))) (do (chain-delta! (r 0) (r 1) (r 2) (r 3) (drop 4 r)) 0)
      (and (= v "chain-check") (>= (count r) 2)) (do (chain-check! (r 0) (rest r)) 0)
      (and (= v "overlay-chain") (>= (count r) 3)) (do (overlay-chain! (r 0) (r 1) (drop 2 r)) 0)
      (and (= v "refreeze") (>= (count r) 4)) (do (refreeze! (r 0) (r 1) (r 2) (drop 3 r)) 0)
      :else (do (println "usage: image-jar write|read|verify|extract|rewrite|append … (see the ns doc)") 2))))

(System/exit (try (run (vec *command-line-args*))
                  (catch Exception e (println (str "IMAGE-JAR FAIL: " (ex-message e))) 1)))
