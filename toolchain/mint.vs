(ns vs.tool.mint
  "mint — the frozen pair minted from a generation (vs/docs/build.md, \"Freezing the pair\"; the driver is
   vs/toolchain/mint). Three steps, one process each:

   `mint records <stream-dir> <n> <out>` packs a generation's record stream — <stream-dir>/all.rec and its modules
   m0.wasm … m<n-1>.wasm, as THE LINK linked them (merged and drophc'd) — into one file, vs1_node.records:
     `VSRECORDS` · version 1 · uleb n · uleb |all.rec| · all.rec · for each module: uleb |m<k>| · m<k>
   A module the link zeroed (a kept member's, an invalid one) is packed at length 0, as it was.

   `mint unpack <records> <dir>` writes <dir>/all.rec and the n modules back, byte for byte (the chain's cut stage
   links them over the template cut: the bootstrap compiler, gen-0).

   `mint pair <pair-dir> <gen.wasm> <gen.names> <gen-manifest> <out-dir> <sha256 of gen.wasm> <sha256 of the pair>
   <sha256 of its manifest> <sha256 of the records> <records count>` writes the pair the template cut takes its members
   from, read against the generation:
     vs1_node.wasm — the pair's bytes, every section but Export byte for byte: the generation's orphans (a member it
       emits no record for and keeps: its source is gone) lose their exports, as vs1-freeze's drop did, and every body
       stays. A body the generation carries as a stub (`unreachable`: a member a record superseded, a body nothing
       reaches) is NOT stubbed here: the bake's raw-use repair reads every pair body (bake.vs `plan-raw-use`, a
       fixpoint over callees), so a stubbed superseded callee takes the `call program/canonraw` the bake puts after a
       live caller's raw use of its result away. MEASURED, the generation's 2,528 stubs stubbed: 37 of the 314 bodies
       the generation runs baked otherwise (`vs.macros/-cache-get` lost two canonraw calls; raw-use 7,977 sites in 940
       bodies -> 257 in 56). The count of such bodies is the receipt's `stubs in the generation`;
     vs1_node.manifest.json — memberNames, entryNames / entryIdxs, memberSigs, perModuleMemberCount and sourceDigests
       without the orphans; `mintedFrom`: the generation, its source commit, the pair it was minted from and the records;
     ground.json and leg-names.json, byte for byte (the legs and their ground rows do not move).

   The pair's body d is the generation's function nimp(gen) + d (the cut's index space under --host-trap-stubs: the
   WASI floor, then the pair's bodies; THE LINK copies the template's functions in order). Refused (exit 1, nothing
   written): an exported body whose function the generation names otherwise; a generation whose manifest names another
   sha256, or no fixed point; an orphan the pair does not export; a kept member whose body the generation stubs. One
   receipt line on success: `MINT: …`. Solution code (rule 16): every computation here is the language's own."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.manifest :as mf]
            [vs.file :as file]))

(defn- fail [msg] (println (str "mint: " msg)) (System/exit 1))

;; ── the record stream, packed ───────────────────────────────────────────────────────────────────────────────────

(def magic "VSRECORDS")

(defn pack-records
  "the stream's all.rec and its n modules as one vs1_node.records"
  [dir n]
  (let [rec (file/read-file (str dir "/all.rec"))
        mods (mapv (fn [k] (file/read-file (str dir "/m" k ".wasm"))) (range n))]
    (b/join-bytes (concat [magic (b/byte-str 1) (b/uleb n) (b/uleb (vs.core/byte-count rec)) rec]
                          (mapcat (fn [m] [(b/uleb (vs.core/byte-count m)) m]) mods)))))

(defn unpack-records
  "a vs1_node.records as [all.rec [module …]]"
  [s]
  (when (or (< (vs.core/byte-count s) 10) (not= (vs.core/byte-subs s 0 9) magic)) (fail "not a vs1_node.records (no VSRECORDS header)"))
  (when (not= (.charCodeAt s 9) 1) (fail (str "vs1_node.records version " (.charCodeAt s 9) " is not 1")))
  (let [n (wasm/uleb s 10) p (wasm/leb-end s 10)
        rl (wasm/uleb s p) p (wasm/leb-end s p)
        rec (vs.core/byte-subs s p (+ p rl))]
    (loop [k 0 p (+ p rl) out []]
      (if (= k n)
        (do (when (not= p (vs.core/byte-count s)) (fail "vs1_node.records has bytes past its last module")) [rec out])
        (let [l (wasm/uleb s p) q (wasm/leb-end s p)]
          (when (> (+ q l) (vs.core/byte-count s)) (fail (str "vs1_node.records: module " k " overruns the file")))
          (recur (inc k) (+ q l) (conj out (vs.core/byte-subs s q (+ q l)))))))))

;; ── JSON, as vs1-freeze reads and writes the manifest ───────────────────────────────────────────────────────────

(defn- json-val
  "the JSON value at p of s, as vs.toolchain.manifest/json-text writes it: an object an [:object k v …], an array a
   vector, the scalars as they read"
  [s p]
  (let [p (loop [p p] (let [c (.charCodeAt s p)] (if (or (= c 32) (= c 10) (= c 13) (= c 9)) (recur (inc p)) p)))
        c (.charCodeAt s p)]
    (cond
      (= c 123) (vec (cons :object (mapcat (fn [[k at]] [k (json-val s at)]) (b/json-entries s p))))
      (= c 91) (mapv (fn [at] (json-val s at)) (b/json-array-positions s p))
      :else (b/json-read s p))))

(defn- obj-get [o k] (loop [i 1] (cond (>= i (count o)) nil (= (nth o i) k) (nth o (inc i)) :else (recur (+ i 2)))))

(defn- obj-set
  "o with key k's value v: in place when o has k, else appended"
  [o k v]
  (loop [i 1]
    (cond (>= i (count o)) (conj (conj o k) v)
          (= (nth o i) k) (assoc o (inc i) v)
          :else (recur (+ i 2)))))

(defn- obj-filter
  "the entries of [:object k v …] whose key keep? accepts"
  [o keep?]
  (vec (cons :object (mapcat (fn [i] (if (keep? (nth o i)) [(nth o i) (nth o (inc i))] [])) (range 1 (count o) 2)))))

(defn- in? [ix k] (>= (b/str-pos ix k) 0))

(defn- decimal "the non-negative integer the digits of s spell (an argv count)" [s]
  (loop [q 0 v 0]
    (if (= q (vs.core/byte-count s))
      v
      (let [c (.charCodeAt s q)]
        (when (or (< c 48) (> c 57)) (fail (str "not a count: " s)))
        (recur (inc q) (+ (* v 10) (- c 48)))))))

(defn- ns-of [s] (vs.core/byte-subs s 0 (.lastIndexOf s "/")))   ;; a byte index, a byte cut (UN §2.6)

(defn- underscores
  "s with every `-` an `_` (a namespace's last segment as the manifest's module key)"
  [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 out []]
      (if (= i n) (apply str out) (recur (inc i) (conj out (if (= (.charCodeAt s i) 45) "_" (vs.core/byte-subs s i (inc i)))))))))

;; ── the module: the Export and Code sections rewritten ──────────────────────────────────────────────────────────

(def stub-body (str (char 0) (char 0) (char 11)))   ;; no locals · unreachable · end: THE LINK's stub

(defn- export-entries
  "the Export section's body [p, e) as [name kind index] entries"
  [s p e]
  (let [n (wasm/uleb s p)]
    (loop [i 0 q (wasm/leb-end s p) out []]
      (if (= i n)
        (do (when (not= q e) (fail "the Export section does not end where its entries do")) out)
        (let [len (wasm/uleb s q) a (wasm/leb-end s q) z (+ a len) kind (.charCodeAt s z) idx (wasm/uleb s (inc z))]
          (recur (inc i) (wasm/leb-end s (inc z)) (conj out [(vs.core/byte-subs s a z) kind idx])))))))

(defn- section-bytes [id body] (b/join-bytes [(b/byte-str id) (b/uleb (vs.core/byte-count body)) body]))

(defn- export-section
  [entries]
  (section-bytes 7 (b/join-bytes (cons (b/uleb (count entries))
                                       (mapcat (fn [[nm kind idx]] [(b/uleb (vs.core/byte-count nm)) nm (b/byte-str kind) (b/uleb idx)]) entries)))))

(defn- rebuild-module
  "the pair's bytes with its Export section's entries `exports`"
  [m exports]
  (let [s (:bytes m)]
    (b/join-bytes (cons (vs.core/byte-subs s 0 8)
                        (map (fn [[id st e h]] (if (= id 7) (export-section exports) (vs.core/byte-subs s h e)))
                             (:sections m))))))

;; ── the generation ──────────────────────────────────────────────────────────────────────────────────────────────

(defn- names-array
  "a .names file's `index TAB name` lines as an array over n functions (nil where a function has no name)"
  [text n]
  (let [out (make-array n)]
    (doseq [l (mf/lines text)]
      (let [t (.indexOf l "\t")]
        (when (> t 0)
          (let [i (loop [q 0 v 0] (if (< q t) (recur (inc q) (+ (* v 10) (- (.charCodeAt l q) 48))) v))]
            (when (< i n) (aset out i (vs.core/byte-subs l (inc t))))))))
    out))

(defn- gen-stub? "the generation carries function f as the stub" [g f]
  (let [s (:bytes g)] (= (vs.core/byte-subs s (wasm/body-start g f) (wasm/body-end g f)) stub-body)))

;; ── the run ─────────────────────────────────────────────────────────────────────────────────────────────────────

(def note
  (str "The frozen pair: the members the template cut (vs/toolchain/bake-cut) takes its member bodies from — one "
       "whole-program module, every member exported by its full name, its host calls as the u.* / h.* / k.* legs THE "
       "LINK binds. vs/toolchain/mint mints it from a generation: the generation's orphans are no members, and every "
       "body stays (the bake's raw-use repair reads them all). The generation's own member functions are vs1_node.records, the record stream THE LINK linked into it: the cut "
       "stage links them over the template cut into gen-0, the compiler that compiles generation 1 (vs/docs/build.md, "
       "\"Freezing the pair\"). sourceDigests holds, for each member whose body is faithful to the source it was "
       "compiled from, the docstring-free digest of that source."))

(defn mint-pair
  [pair-dir gen-path names-path gen-man-path out-dir sha-gen sha-pair sha-man sha-records n-records]
  (b/init-bytes!)
  (let [pair (file/read-file (str pair-dir "/vs1_node.wasm"))
        man-text (file/read-file (str pair-dir "/vs1_node.manifest.json"))
        gen-bytes (file/read-file gen-path)
        _ (when (not= (vs.core/byte-subs pair 0 4) (str (char 0) "asm")) (fail "vs1_node.wasm is not a wasm module"))
        m (wasm/parse pair)
        g (wasm/parse-code gen-bytes)
        nimp (:nimp m) nd (:ndef m) base (:nimp g)
        gnames (names-array (file/read-file names-path) (wasm/func-count g))
        gman (json-val (file/read-file gen-man-path) 0)
        gen (obj-get gman "generation")
        _ (when (not= (obj-get gman "sha256") sha-gen) (fail (str gen-man-path " names " (obj-get gman "sha256") ", not " gen-path " (" sha-gen ")")))
        _ (when (not= true (obj-get gen "fixedPoint")) (fail "the generation is not a fixed point"))
        _ (when (< (wasm/func-count g) (+ base nd)) (fail "the generation has fewer functions than the pair has bodies"))
        man (json-val man-text 0)
        exports (let [sec (wasm/section m 7)] (export-entries pair (first sec) (second sec)))
        member-names (obj-get man "memberNames")
        ;; the exported bodies, checked against the generation's names: the pair's body d is its function base + d
        _ (doseq [[nm kind idx] exports]
            (when (and (= kind 0) (>= idx nimp))
              (let [have (aget gnames (+ base (- idx nimp)))]
                (when (not= have nm) (fail (str "the generation's function " (+ base (- idx nimp)) " is " (pr-str have) ", not the pair's " nm))))))
        export-ix (b/str-index (mapv first exports))
        body-of (fn [nm] (let [p (b/str-pos export-ix nm)] (if (< p 0) -1 (- (nth (nth exports p) 2) nimp))))
        orphans (mapv (fn [o] (obj-get o "name")) (obj-get gen "orphans"))
        _ (doseq [o orphans] (when (< (body-of o) 0) (fail (str "orphan " o " is not a member the pair exports"))))
        orphan-ix (b/str-index orphans)
        stub? (int-array nd)
        _ (loop [d 0] (when (< d nd) (when (gen-stub? g (+ base d)) (aset stub? d 1)) (recur (inc d))))
        _ (doseq [k (obj-get gen "kept")]
            (let [d (body-of (obj-get k "name"))]
              (when (and (>= d 0) (= 1 (aget stub? d))) (fail (str "kept member " (obj-get k "name") " is a stub in the generation")))))
        stubs (reduce + 0 (map (fn [d] (aget stub? d)) (range nd)))
        out-exports (vec (remove (fn [[nm kind _]] (and (= kind 0) (in? orphan-ix nm))) exports))
        bytes (rebuild-module m out-exports)
        keep-at (vec (keep (fn [i] (when (not (in? orphan-ix (nth member-names i))) i)) (range (count member-names))))
        per-module (reduce (fn [o d]
                             (let [ns (ns-of d)
                                   k (if (= ns "vs.jit-wasm") "jit_wasm" (underscores (vs.core/byte-subs ns (inc (.lastIndexOf ns ".")))))
                                   v (obj-get o k)]
                               (when (nil? v) (fail (str "perModuleMemberCount has no module for " d)))
                               (obj-set o k (dec v))))
                           (obj-get man "perModuleMemberCount") orphans)
        old-digests (obj-get man "sourceDigests")
        digests (obj-filter old-digests (fn [k] (not (in? orphan-ix k))))
        out-man (-> man
                    (obj-set "entryNames" (mapv (fn [i] (nth (obj-get man "entryNames") i)) keep-at))
                    (obj-set "entryIdxs" (mapv (fn [i] (nth (obj-get man "entryIdxs") i)) keep-at))
                    (obj-set "memberNames" (mapv (fn [i] (nth member-names i)) keep-at))
                    (obj-set "bytesLen" (vs.core/byte-count bytes))
                    (obj-set "note" note)
                    (obj-set "perModuleMemberCount" per-module)
                    (obj-set "memberSigs" (obj-filter (obj-get man "memberSigs") (fn [k] (not (in? orphan-ix k)))))
                    (obj-set "sourceDigests" digests)
                    (obj-set "mintedFrom" [:object
                                           "generation" sha-gen
                                           "sourceCommit" (obj-get gen "sourceCommit")
                                           "pair" sha-pair
                                           "manifest" sha-man
                                           "records" [:object "file" "vs1_node.records" "sha256" sha-records "count" n-records]
                                           "stubsInGeneration" stubs
                                           "orphansDropped" orphans]))]
    (file/write-file (str out-dir "/vs1_node.wasm") bytes)
    (file/write-file (str out-dir "/vs1_node.manifest.json") (str (mf/json-text out-man "") "\n"))
    (file/write-file (str out-dir "/ground.json") (file/read-file (str pair-dir "/ground.json")))
    (file/write-file (str out-dir "/leg-names.json") (file/read-file (str pair-dir "/leg-names.json")))
    (println (str "MINT: bodies " nd ", " stubs " of them stubs in the generation " (subs sha-gen 0 16) " (kept: the bake reads them)"
                  " · exports dropped " (count orphans) " (" (apply str (interpose " " orphans)) ")"
                  " · sourceDigests " (quot (dec (count digests)) 2) " of " (quot (dec (count old-digests)) 2)
                  " · records " n-records " · " (vs.core/byte-count pair) " -> " (vs.core/byte-count bytes) " B"))))

(let [args (vec *command-line-args*)]
  (cond (and (= (count args) 4) (= (first args) "records"))
        (do (b/init-bytes!)
            (let [n (decimal (nth args 2))
                  out (pack-records (nth args 1) n)]
              (file/write-file (nth args 3) out)
              (println (str "MINT-RECORDS: " n " modules · " (vs.core/byte-count out) " B"))))
        (and (= (count args) 3) (= (first args) "unpack"))
        (do (b/init-bytes!)
            (let [[rec mods] (unpack-records (file/read-file (nth args 1)))
                  dir (nth args 2)]
              (file/write-file (str dir "/all.rec") rec)
              (doseq [k (range (count mods))] (file/write-file (str dir "/m" k ".wasm") (nth mods k)))
              (println (str "MINT-UNPACK: " (count mods) " modules · all.rec " (vs.core/byte-count rec) " B"))))
        (and (= (count args) 11) (= (first args) "pair"))
        (mint-pair (nth args 1) (nth args 2) (nth args 3) (nth args 4) (nth args 5)
                   (nth args 6) (nth args 7) (nth args 8) (nth args 9) (decimal (nth args 10)))
        :else (fail (str "usage: records <stream-dir> <n> <out> | unpack <records> <dir> | pair <pair-dir> <gen.wasm> "
                         "<gen.names> <gen-manifest> <out-dir> <sha-gen> <sha-pair> <sha-manifest> <sha-records> <n>"))))
