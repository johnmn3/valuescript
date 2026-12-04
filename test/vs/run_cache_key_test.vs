;; vs-test-timeout: 900 — composes vs.main.build and vs.main.run, as main_test.vs does (its compile: 133-185 s at load 6-11)
(ns run-cache-key-test
  "THE KEY NAMES THE BUILDER (src/vs/main/run.vs run-cache-key, 2026-11-30): the front's run cache (vs/run-fast,
   vs/run-mesh) names an entry by the tree, the program, the builder's digest and, when VS_CLI_SESSION_IMAGE names one,
   the session image's digest. MEASURED before (docs/PERF-SCOREBOARD.md §8, Perf-C 2026-11-30 3:24–3:28 AM ET): a run cache
   keyed by tree and program served the first compile to every later run naming another builder or image. Builders and
   images here are scratch files under the tree's ignored .work/ (vs test preopens the tree at `/`); the digests are
   of their bytes, so two builders are two contents, whatever their paths."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.main :as main]
            [vs.main.build :as b]
            [vs.main.fs :as fs]
            [vs.main.run :as run]))

(def scratch "/.work/run-cache-key-test")

(def prog "/test/vs/main/fixtures/app/core.vs")

(defn- put! [p text] (fs/mkdirs (.slice p 0 (.lastIndexOf p "/"))) (fs/write-file p text) p)

(defn- ctx-of [env] (main/context "" "/" (merge {"XDG_CACHE_HOME" (str scratch "/cache")} env)))

(defn- sha16 [text] (.slice (b/sha256-hex text) 0 16))

(defn- key-of [env] (run/run-cache-key (ctx-of env) prog))

(fs/rm-rf scratch)
(def b1 (put! (str scratch "/one/valuescript.wasm") "builder one"))
(def b2 (put! (str scratch "/two/valuescript.wasm") "builder two"))
(def i1 (put! (str scratch "/img/one.wasm") "image one"))
(def i2 (put! (str scratch "/img/two.wasm") "image two"))

(deftest two-builders-are-two-keys
  (let [k1 (key-of {"VALUESCRIPT_PATH" b1})
        k2 (key-of {"VALUESCRIPT_PATH" b2})]
    (is (not= k1 k2))
    (is (str/ends-with? k1 (str "@@b" (sha16 "builder one"))))
    (is (str/ends-with? k2 (str "@@b" (sha16 "builder two"))))
    (testing "the tree and the program still lead the key"
      (is (str/starts-with? k1 (str "@@" (str/replace prog #"/" "%") "@@b"))))))

(deftest the-same-builder-is-the-same-key
  (is (= (key-of {"VALUESCRIPT_PATH" b1}) (key-of {"VALUESCRIPT_PATH" b1})))
  (testing "the digest is the bytes', not the path's: one content at two paths is one key's builder part"
    (let [b1c (put! (str scratch "/copy/valuescript.wasm") "builder one")]
      (is (= (last (str/split (key-of {"VALUESCRIPT_PATH" b1}) #"@@"))
             (last (str/split (key-of {"VALUESCRIPT_PATH" b1c}) #"@@")))))))

(deftest a-builder-replaced-at-its-path-is-a-new-key
  (let [p (put! (str scratch "/swap/valuescript.wasm") "builder before")
        k1 (key-of {"VALUESCRIPT_PATH" p})
        _ (put! p "builder after, longer")
        k2 (key-of {"VALUESCRIPT_PATH" p})]
    (is (not= k1 k2))
    (is (str/ends-with? k2 (str "@@b" (sha16 "builder after, longer"))))))

(deftest the-session-image-is-in-the-key-when-named
  (let [k0 (key-of {"VALUESCRIPT_PATH" b1})
        k1 (key-of {"VALUESCRIPT_PATH" b1 "VS_CLI_SESSION_IMAGE" i1})
        k2 (key-of {"VALUESCRIPT_PATH" b1 "VS_CLI_SESSION_IMAGE" i2})]
    (is (not (str/includes? k0 "@@s")))
    (is (str/ends-with? k1 (str "@@s" (sha16 "image one"))))
    (is (not= k1 k2))
    (is (= k1 (key-of {"VALUESCRIPT_PATH" b1 "VS_CLI_SESSION_IMAGE" i1}))))
  (testing "session-image-id names a named image by path and bytes (the compile cache key and the run switches)"
    (is (= (str "image:" i1 ":" (sha16 "image one")) (b/session-image-id (ctx-of {"VS_CLI_SESSION_IMAGE" i1}))))
    (let [p (put! (str scratch "/img/swap.wasm") "image before")
          s1 (b/session-image-id (ctx-of {"VS_CLI_SESSION_IMAGE" p}))
          _ (put! p "image after, relinked")
          s2 (b/session-image-id (ctx-of {"VS_CLI_SESSION_IMAGE" p}))]
      (is (not= s1 s2)))))

(deftest two-builders-keep-two-mesh-entries
  (let [tw1 (put! (str scratch "/m1/prog.threads.wasm") "module of builder one")
        _ (put! (str tw1 ".tcb.json") "{}")
        tw2 (put! (str scratch "/m2/prog.threads.wasm") "module of builder two")
        _ (put! (str tw2 ".tcb.json") "{}")
        c1 (ctx-of {"VALUESCRIPT_PATH" b1})
        c2 (ctx-of {"VALUESCRIPT_PATH" b2})
        root (str scratch "/cache/vs/run-mesh")]
    (fs/rm-rf root)
    (is (nil? (run/run-mesh-hit c1 prog "1" "embed")))
    (run/run-mesh-put! c1 prog "1" "embed" tw1 (str scratch "/m1/prog.threads.names"))
    (testing "the same builder hits its own entry"
      (let [h (run/run-mesh-hit (ctx-of {"VALUESCRIPT_PATH" b1}) prog "1" "embed")]
        (is (some? h))
        (is (= "module of builder one" (fs/read-text (:tw h))))))
    (testing "another builder of the same tree and program is a miss, never the first builder's module"
      (is (nil? (run/run-mesh-hit c2 prog "1" "embed"))))
    (run/run-mesh-put! c2 prog "1" "embed" tw2 (str scratch "/m2/prog.threads.names"))
    (testing "two builders, two entries, each answering its own module"
      (is (= 2 (count (remove (fn [n] (str/starts-with? n ".")) (fs/list-names root)))))
      (is (= "module of builder one" (fs/read-text (:tw (run/run-mesh-hit (ctx-of {"VALUESCRIPT_PATH" b1}) prog "1" "embed")))))
      (is (= "module of builder two" (fs/read-text (:tw (run/run-mesh-hit (ctx-of {"VALUESCRIPT_PATH" b2}) prog "1" "embed"))))))))

;; THE KEPT DIGEST, SHARED (2026-11-30, John 8:48 AM ET): <cache>/vs/sha/<path, each / as %> holds one line
;; `<dev>:<ino>:<size>:<mtime ns> <hex>` — written here (b/file-sha), by scripts/vs-wasm-leg's file_sha, and read by
;; src/term/hosts/c/mesh.c (`vs-embed mesh --run-cache`, bin/vs's hand-off) for the builder's and the image's part of the key.
;; A line is believed only for the signature it names: a relinked builder is hashed again, never answered by the old line.
(defn- kept-file [p] (str scratch "/cache/vs/sha/" (str/replace p #"/" "%")))

(deftest the-kept-line-is-one-signature-and-one-digest
  (let [p (put! (str scratch "/kept/valuescript.wasm") "builder kept")
        _ (key-of {"VALUESCRIPT_PATH" p})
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
    (is (str/ends-with? (key-of {"VALUESCRIPT_PATH" p}) (str "@@b" (sha16 "builder true"))))
    (testing "and the line is rewritten for the file's own signature"
      (is (str/ends-with? (fs/read-text (kept-file p)) (b/sha256-hex "builder true"))))))

(deftest a-session-image-relinked-at-its-path-is-a-new-key
  (let [p (put! (str scratch "/img/relink.wasm") "image before")
        k1 (key-of {"VALUESCRIPT_PATH" b1 "VS_CLI_SESSION_IMAGE" p})
        _ (put! p "image after, relinked")
        k2 (key-of {"VALUESCRIPT_PATH" b1 "VS_CLI_SESSION_IMAGE" p})]
    (is (not= k1 k2))
    (is (str/ends-with? k2 (str "@@s" (sha16 "image after, relinked"))))))

;; THE MOVE ACROSS DEVICES (fs/move-file, 2026-11-30): a compile's outputs leave TMPDIR by move-file. On one file system
;; it is one rename; across two (the native receipts: TMPDIR=/tmp on /dev/vdc, the output on /dev/vdb — this runner
;; preopens one tree, so the copy arm is exercised there, lanes/run-cache-key/move-*.txt) the bytes are copied beside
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
