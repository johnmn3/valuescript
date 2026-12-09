;; vs-test-timeout: 900 — composes vs.main.build, as main_test.vs does (its compile: 133-185 s at load 6-11)
(ns kept-digest-test
  "THE KEPT DIGEST (b/file-sha) and THE MOVE ACROSS DEVICES (fs/move-file). Until 2026-12-08 this file was
   run_cache_key_test and also held the whole-program run cache's key (run-cache-key, vs/run-fast, vs/run-mesh); that
   cache is gone (John 2026-12-08: caching by the hash of a whole program is ruled illegal) and its cases with it.
   Scratch files live under the tree's ignored .work/ (vs test preopens the tree at `/`)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.main :as main]
            [vs.main.build :as b]
            [vs.main.fs :as fs]))

(def scratch "/.work/kept-digest-test")

(defn- put! [p text] (fs/mkdirs (.slice p 0 (.lastIndexOf p "/"))) (fs/write-file p text) p)

(defn- ctx-of [env] (main/context "" "/" (merge {"XDG_CACHE_HOME" (str scratch "/cache")} env)))

(fs/rm-rf scratch)

;; THE KEPT DIGEST, SHARED (2026-11-30, John 8:48 AM ET): <cache>/vs/sha/<path, each / as %> holds one line
;; `<dev>:<ino>:<size>:<mtime ns> <hex>`, written by b/file-sha. A line is believed only for the signature it names: a
;; rewritten file is hashed again, never answered by the old line.
(defn- kept-file [p] (str scratch "/cache/vs/sha/" (str/replace p #"/" "%")))

(deftest the-kept-line-is-one-signature-and-one-digest
  (let [p (put! (str scratch "/kept/valuescript.wasm") "builder kept")
        _ (b/file-sha (ctx-of {}) p)
        line (fs/read-text (kept-file p))]
    (is (some? line))
    (is (re-matches #"[0-9]+:[0-9]+:[0-9]+:[0-9]+ [0-9a-f]{64}" (or line "")))
    (is (str/ends-with? (or line "") (b/sha256-hex "builder kept")))))

;; EVERY FIELD UNSIGNED (2026-11-30 4:55 PM ET): wasmtime's WASI answers a hashed 64-bit inode, half of them >= 2^63; the
;; signature prints each u64 as its unsigned decimal (stat -c and mesh.c's %llu), never the negative twin. 32 files: on the
;; leg the chance none of them reaches the top bit is 2^-32, so the >= 2^63 arm is exercised every run there.
(deftest every-stat-sig-field-is-an-unsigned-decimal
  (doseq [i (range 32)]
    (let [p (put! (str scratch "/sig/f" i ".bin") (str "file " i))
          s (fs/stat-sig p)]
      (is (re-matches #"[0-9]+:[0-9]+:[0-9]+:[0-9]+" (or s "")) (str p " " s)))))

(deftest a-kept-line-of-another-signature-is-not-believed
  (let [p (put! (str scratch "/forged/valuescript.wasm") "builder true")]
    (put! (kept-file p) (str "1:2:3:4 " (b/sha256-hex "builder forged")))
    (is (= (b/sha256-hex "builder true") (b/file-sha (ctx-of {}) p)))
    (testing "and the line is rewritten for the file's own signature"
      (is (str/ends-with? (fs/read-text (kept-file p)) (b/sha256-hex "builder true"))))))

(deftest a-file-rewritten-at-its-path-is-a-new-digest
  (let [p (put! (str scratch "/img/relink.wasm") "image before")
        d1 (b/file-sha (ctx-of {}) p)
        _ (put! p "image after, relinked")
        d2 (b/file-sha (ctx-of {}) p)]
    (is (not= d1 d2))
    (is (= d2 (b/sha256-hex "image after, relinked")))))

;; THE MOVE ACROSS DEVICES (fs/move-file, 2026-11-30): a compile's outputs leave TMPDIR by move-file. On one file system
;; it is one rename; across two (the native receipts: TMPDIR=/tmp on /dev/vdc, the output on /dev/vdb — this runner
;; preopens one tree, so the copy arm is exercised there, lanes/run-cache-key/move-*.txt (history: ebbdac9e7)) the bytes are copied beside
;; the destination and renamed in. Either way: the destination holds the source's bytes, the source is gone.
(deftest move-file-moves-bytes-and-leaves-no-source
  (let [src (str scratch "/move/from/core.wasm")
        dst (str scratch "/move/to/core.wasm")
        bytes (fs/read-text "/src/vs/kernel/wasm/core.wasm")]
    (fs/mkdirs (str scratch "/move/from")) (fs/mkdirs (str scratch "/move/to"))
    (fs/write-file src bytes)
    (is (fs/move-file src dst))
    (is (not (fs/file? src)))
    (is (= (fs/size "/src/vs/kernel/wasm/core.wasm") (fs/size dst)))
    (is (= bytes (fs/read-text dst)))
    (testing "a source that is not there moves nothing and leaves no part beside the destination"
      (is (not (fs/move-file (str scratch "/move/from/absent.wasm") (str scratch "/move/to/absent.wasm"))))
      (is (= ["core.wasm"] (vec (fs/list-names (str scratch "/move/to"))))))))
