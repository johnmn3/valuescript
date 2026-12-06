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
   Each verb prints one result line with its own ms split."
  {:vs/lang true}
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
                    " · modules " (count mods) " · bytes " (count zip) " · read " (- t1 t0) " ms · pack " (- t2 t1)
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
    (println (str "IMAGE-JAR read: " p " · bytes " (count bs) " · entries " (count ents) " · manifest modules "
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
      (println (str "IMAGE-JAR rewrite: " (count (pairs args)) " entries replaced · bytes " (count zip) " · read + walk "
                    (- t1 t0) " ms · pack " (- t2 t1) " ms · write " (- t3 t2) " ms · total " (- t3 t0) " ms")))))

;; ── append: the zip's own update path (new local entries after the old bytes, then a whole new central directory) ──

(defn- u16 [v] (b/bytes-of-ints [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)]))
(defn- u32 [v] (b/bytes-of-ints [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)
                                 (bit-and (unsigned-bit-shift-right v 16) 255) (bit-and (unsigned-bit-shift-right v 24) 255)]))

(defn- cd-rows
  "the central directory's rows as [name raw-row-bytes] in order, from jar bytes (STORE, no comment)"
  [bs]
  (let [n (count bs) nents (b/u16-at bs (- n 12)) cd-off (b/u32-at bs (- n 6))]
    (loop [i 0 p cd-off out []]
      (if (= i nents) out
          (let [nl (b/u16-at bs (+ p 28)) xl (b/u16-at bs (+ p 30)) cl (b/u16-at bs (+ p 32))
                len (+ 46 nl xl cl)]
            (recur (inc i) (+ p len) (conj out [(subs bs (+ p 46) (+ p 46 nl)) (subs bs p (+ p len))])))))))

(defn- append! [p args]
  (let [t0 (now)
        bs (read-bytes p)
        base (count bs)
        rows (cd-rows bs)
        t1 (now)
        news (mapv (fn [[n f]] (let [d (read-bytes f)] {:name n :bytes d :crc (jar/crc32 d)})) (pairs args))
        locals (loop [es news off base out []]
                 (if (empty? es) out
                     (let [e (first es) nm (:name e) d (:bytes e) sz (count d)
                           rec (b/join-bytes [(u32 67324752) (u16 20) (u16 0) (u16 0) (u16 0) (u16 0) (u32 (:crc e))
                                              (u32 sz) (u32 sz) (u16 (count nm)) (u16 0) nm d])]
                       (recur (rest es) (+ off (count rec)) (conj out (assoc e :off off :rec rec))))))
        new-off (+ base (reduce + (map #(count (:rec %)) locals)))
        replaced (set (map :name news))
        new-rows (map (fn [e] (let [nm (:name e) sz (count (:bytes e))]
                                (b/join-bytes [(u32 33639248) (u16 20) (u16 20) (u16 0) (u16 0) (u16 0) (u16 0)
                                               (u32 (:crc e)) (u32 sz) (u32 sz) (u16 (count nm)) (u16 0) (u16 0)
                                               (u16 0) (u16 0) (u32 0) (u32 (:off e)) nm])))
                      locals)
        cd (b/join-bytes (concat (map second (remove #(contains? replaced (first %)) rows)) new-rows))
        nall (+ (count (remove #(contains? replaced (first %)) rows)) (count locals))
        tail (b/join-bytes (concat (map :rec locals)
                                   [cd (u32 101010256) (u16 0) (u16 0) (u16 nall) (u16 nall) (u32 (count cd))
                                    (u32 new-off) (u16 0)]))
        t2 (now)]
    (write-bytes! p tail 1)
    (let [t3 (now)]
      (println (str "IMAGE-JAR append: " (count news) " entries replaced · appended " (count tail) " bytes · file now "
                    (+ base (count tail)) " · read + cd " (- t1 t0) " ms · build " (- t2 t1) " ms · write " (- t3 t2)
                    " ms · total " (- t3 t0) " ms")))))

(defn- run [a]
  (let [v (first a) r (vec (rest a))]
    (cond
      (and (= v "write") (<= 4 (count r) 5)) (do (apply write! r) 0)
      (and (= v "read") (= 1 (count r))) (do (read! (first r)) 0)
      (and (= v "verify") (= 1 (count r))) (verify! (first r))
      (and (= v "extract") (= 2 (count r))) (do (apply extract! r) 0)
      (and (= v "rewrite") (>= (count r) 4) (even? (count r))) (do (rewrite! (r 0) (r 1) (drop 2 r)) 0)
      (and (= v "append") (>= (count r) 3) (odd? (count r))) (do (append! (r 0) (rest r)) 0)
      :else (do (println "usage: image-jar write|read|verify|extract|rewrite|append … (see the ns doc)") 2))))

(System/exit (try (run (vec *command-line-args*))
                  (catch Exception e (println (str "IMAGE-JAR FAIL: " (ex-message e))) 1)))
