(ns vs.toolchain.install-objs
  "vs.toolchain.install-objs — the installer's shipped native object (Release R5, docs/release/INSTALLERS.md): pure
   helpers for toolchain/vs-install.vs.

   An installer ships its module's universal C (<I>/cache/<key>/c, tier 2: compiled by the user's cc on the first
   run). It also ships the native object built on the build host, where the launcher (src/engine/aot/vs-aot.c, THE
   OFFICIAL PREBUILT, WHERE IT LIES) looks first: <aot>/prebuilt/<key>/<HOST>/module.so, keyed by the module's cache
   key (cache law: toolchain id, module sha256, names sha256) and the host alone, read in place before the recipe is
   asked for (no cc --version, no copy into the cache). In an installer <aot> is <I>/toolchain/aot (VS_AOT_DIR), so
   the object goes to <I>/toolchain/aot/prebuilt/<key>/<HOST>/module.so. On a matching host and toolchain the first
   run execs it and needs no cc; another host or toolchain is another path, a miss, and the launcher compiles the
   shipped C as before."
  (:require [clojure.string :as str]
            [vs.toolchain.sha256 :as sha]))

(defn key-of
  "the launcher's cache key of a module (vs-aot.c native_object, the cache law):
   sha256(\"toolchain:<id>\\nmodule:<sha256>\\n[names:<sha256>\\n]\"); names-bytes nil for an unnamed module"
  [tid wasm-bytes names-bytes]
  (sha/hex (str "toolchain:" tid "\nmodule:" (sha/hex wasm-bytes) "\n"
                (when names-bytes (str "names:" (sha/hex names-bytes) "\n")))))

(defn host-of-object
  "the host of a module.so path the launcher printed: its directory is <HOST>.<recipe8> (a cc build) or <HOST> (an
   official prebuilt); nil when the path has no such directory"
  [obj]
  (let [parts (str/split obj #"/")
        d (when (>= (count parts) 2) (nth parts (- (count parts) 2)))]
    (when (and (seq d) (= "module.so" (last parts)))
      (let [i (str/index-of d ".")] (if i (subs d 0 i) d)))))

(defn prebuilt-rel
  "where an installer ships its native object, relative to <I>: the launcher's in-place prebuilt lookup path"
  [key host]
  (str "toolchain/aot/prebuilt/" key "/" host "/module.so"))

(defn prebuilt-row
  "INSTALL.edn :native :prebuilt for the shipped object"
  [key host obj-bytes]
  {:host host :path (prebuilt-rel key host) :sha256 (sha/hex obj-bytes) :bytes (vs.core/byte-count obj-bytes)})

(defn prebuilt-problems
  "vs-install check of the shipped object: row (INSTALL.edn :native :prebuilt, nil for an installer that ships none:
   no problem), key (the key the check recomputed), read-rel (fn [rel] -> bytes or nil). -> problem strings"
  [row key read-rel]
  (if (nil? row)
    []
    (let [want (when (string? (:host row)) (prebuilt-rel key (:host row)))
          bs (when (string? (:path row)) (read-rel (:path row)))]
      (vec (concat
            (when-not (= want (:path row))
              [(str "the shipped native object " (pr-str (:path row)) " is not at the launcher's lookup path for key "
                    (subs key 0 (min 12 (count key))) " (" (pr-str want) ")")])
            (cond (nil? bs) [(str (:path row) " (the shipped native object) is absent")]
                  (not= (sha/hex bs) (:sha256 row)) [(str (:path row) " sha256 is not INSTALL.edn's")]
                  (not= (vs.core/byte-count bs) (:bytes row)) [(str (:path row) " size is not INSTALL.edn's")]
                  :else nil))))))

(def prebuilt-first-run
  "INSTALL.edn :native :first-run when the installer ships its native object"
  "on this host and toolchain: the launcher's in-place prebuilt, no cc")

(def cc-first-run
  "INSTALL.edn :native :first-run when the installer ships only the universal C"
  "tier 2: the host's cc")

(defn first-run
  "INSTALL.edn :native :first-run, decided by the :prebuilt row the same manifest writes: a shipped object (prow)
   is the launcher's in-place prebuilt; no row (nil) is tier 2, the host's cc"
  [prow]
  (if prow prebuilt-first-run cc-first-run))
