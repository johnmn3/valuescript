(ns eval-snap-pages-test
  "THE FIRST -e AFTER AN INSTALL RUNS AT FULL SPEED, AND STAYS THAT WAY. John 2026-12-07, said four times: \"stop forcing
   users to compile what can already be pre-compiled, other than the expression or file itself, before they try on the
   first time\" — and: \"This time, when you get it working, keep it that way.\" For two weeks it went on and off. The
   pieces that make it hold, each pinned here so a change that drops one fails a test rather than a user's first run:

   1. toolchain/eval-snap.vs grows the evaluator's memory to SNAP-PAGES before the dump, so every machine's dump has
      one length and the engine pack's snap.wasm (baked for that length, with its object) is the one every machine
      uses. Without it the pack missed by length on the next machine (993 pages on the pack's builder, 1009 on the
      session box, MEASURED 2026-12-07) and that machine compiled its own evaluator for 106 s.
   2. The pack's snap.dumplen, where a pack is installed, is SNAP-PAGES pages plus the globals: the pack's own
      evaluator did not pass SNAP-PAGES (one that did would dump its own length and miss on every other machine).
   3. aot/vs.c keys the evaluator without the working directory (vs-e-snap-v2), and toolchain/eval-any.vs reads the
      directory's project after the snap point, so the evaluator an install prepares serves every directory.
   4. bin/vs prepares it when it installs or upgrades an engine pack (VS_E_SNAP_SYNC=1, in the foreground).
   5. aot/vs.c does not compile around a pack that misses: the wasmtime fallback is not taken under the pack.

   The measure itself is docs/release/mac-seat.sh's gate: on a fresh clone and an empty cache, the first
   `vs -e '(+ 1 2 3)'` after the install prints 6 in 50 ms or less and starts no build."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]))

(defn- text [p] (if (fs/file? p) (fs/read-text p) ""))

(defn- snap-pages []
  (when-let [m (re-find #"\(def SNAP-PAGES (\d+)\)" (text "toolchain/eval-snap.vs"))]
    (parse-long (nth m 1))))

(deftest the-dump-is-one-size
  (let [n (snap-pages)]
    (is (some? n) "toolchain/eval-snap.vs defines SNAP-PAGES")
    (testing "room for the evaluator: its own memory at the snap point was 993-1009 pages (MEASURED 2026-12-07)"
      (is (>= (or n 0) 1280)))
    (testing "the dump grows to it first (memory.grow of SNAP-PAGES - memory.size)"
      (is (str/includes? (text "toolchain/eval-snap.vs") "(by 0x41 (s* SNAP-PAGES) 0x3f 0 0x6b 0x40 0 0x1a)")))))

(deftest the-installed-pack-fits
  (let [p "src/engine/aot/prebuilt/eval-any/snap.dumplen" n (snap-pages)]
    (if-not (fs/file? p)
      (is true "no engine pack installed in this tree: nothing to read")
      (let [len (parse-long (str/trim (fs/read-text p))) base (* (or n 0) 65536)]
        (testing "the pack's evaluator dumped SNAP-PAGES pages plus its globals (fewer than 8 pages of them)"
          (is (<= base len (+ base (* 8 65536))) (str "snap.dumplen " len ", SNAP-PAGES " n)))))))

(deftest the-evaluator-serves-every-directory
  (let [c (text "src/engine/aot/vs.c") a (text "toolchain/eval-any.vs")]
    (is (str/includes? c "sha_update(&s, \"vs-e-snap-v2\\n\", 13);"))
    (testing "snap_dir hashes no working directory (the REPL's own keys, repl_snap_dir and the entry's, are not this)"
      (let [i (str/index-of c "static int snap_dir(") j (when i (str/index-of c "sha_hex(&s, hex);" i))]
        (is (and i j))
        (is (not (str/includes? (subs c (or i 0) (or j 0)) "sha_update(&s, CWD")))))
    (testing "eval-any reads the project after the snap point, never before it"
      (let [i-snap (str/index-of a "(eval-any-snap-point)\n") i-cp (str/index-of a "(rs/project-classpath)")]
        (is (and i-snap i-cp (< i-snap i-cp)))))))

(deftest the-install-prepares-it
  (let [b (text "bin/vs") c (text "src/engine/aot/vs.c")]
    (is (str/includes? b "bash \"$r/toolchain/engine-prebuilt/fetch.sh\" \"$r\" || return $?\n  [ \"${VS_UPGRADE:-}\" = 1 ] || vs_prepare"))
    (is (str/includes? b "VS_E_SNAP_SYNC=1 VS_E_TIER=0 \"$n\" -e '(+ 1 2)'"))
    (is (str/includes? c "const char *sy = getenv(\"VS_E_SNAP_SYNC\");") "snap_kick waits when the install asks")
    (is (str/includes? c "if (!native_ok && w[0] && !packed_miss) {") "no wasmtime compile around a pack miss")))

;; THE UPGRADE ENDS WITH EVERY COMMAND HOT (John 2026-12-08: "When the upgrade is shown to be complete, _all_ fucking
;; `vs ...` calls should be going at full speed." The Mac's upgrade had left the REPL building in the background).
(deftest the-upgrade-prepares-every-command
  (let [b (text "bin/vs") c (text "src/engine/aot/vs.c") r (text "src/repl/repl.vs")]
    (testing "the upgrade verb prepares after the front's rebuild, then says it is complete"
      (let [i-v (str/index-of b "\"$n\" --version || exit $?") i-p (when i-v (str/index-of b "  vs_prepare\n" i-v))
            i-c (when i-p (str/index-of b "upgrade complete: every" i-p))]
        (is (and i-v i-p i-c))))
    (testing "the preparation waits for the REPL's start image"
      (is (str/includes? b "VS_REPL_SNAP_SYNC=2 \"$n\"")))
    (testing "repl_snap_dir hashes no working directory"
      (let [i (str/index-of c "static int repl_snap_dir(") j (when i (str/index-of c "sha_hex(&s, hex);" i))]
        (is (and i j))
        (is (str/includes? (subs c (or i 0) (or j 0)) "vs-repl-snap-v2"))
        (is (not (str/includes? (subs c (or i 0) (or j 0)) "sha_update(&s, CWD")))))
    (testing "the REPL reads the project after its snap point, never before it"
      (let [i-snap (str/index-of r "(repl-snap-point)\n") i-cp (str/index-of r "(rs/project-classpath)")]
        (is (and i-snap i-cp (< i-snap i-cp)))))))
