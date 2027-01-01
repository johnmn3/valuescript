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
   4. aot/vs.c waits for it when asked (VS_E_SNAP_SYNC=1); the install's preparation step moves into aot/vs.c (bin/vs
      stays a stub: John 2026-12-08, "python and bash are illegal").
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

;; THE EVALUATOR SERVES EVERY TERMINAL: its key holds the variables its initialisation reads and no other. Until 2026-12-25
;; it held TMPDIR and every XDG_*, so an editor, cron, or the next login (XDG_SESSION_ID) found no evaluator: its first -e
;; took 238-340 ms, not 20-30, and built the same 55 MB image again behind the user.
(deftest the-evaluator-serves-every-terminal
  (let [c (text "src/engine/aot/vs.c") i (str/index-of c "static char *snap_env(void) {")
        j (when i (str/index-of c "THE RELEASE'S DELTAS" i)) f (if (and i j) (subs c i j) "")]
    (is (and i j) "aot/vs.c defines snap_env")
    (is (str/includes? f "strncmp(s, \"XDG_CACHE_HOME=\", 15)") "the cache home is in the key (session.vs release-dir reads it)")
    (is (not (str/includes? f "\"XDG_\"")) "no other XDG_* variable is")
    (is (not (str/includes? f "TMPDIR")) "nor TMPDIR")
    (is (str/includes? f "!strncmp(s, \"VS_E_REST=\", 10)") "a line's own text, the rest after its definitions, is not in it")
    (testing "the evaluator's sources read no other XDG_* variable and no TMPDIR"
      (doseq [p ["toolchain/eval-any.vs" "src/repl/repl.vs" "src/vs/repl/session.vs" "src/vs/repl/eval.vs" "src/vs/main/fs.vs"
                 "src/vs/main/read.vs"]]
        (is (= [] (remove #{"XDG_CACHE_HOME"} (map second (re-seq #"getenv \"((?:XDG_|TMPDIR)[A-Z_]*)\"" (text p))))) p)))))

(deftest the-pack-is-never-compiled-around
  (let [c (text "src/engine/aot/vs.c")]
    (is (str/includes? c "const char *sy = getenv(\"VS_E_SNAP_SYNC\");") "snap_kick waits when asked (VS_E_SNAP_SYNC)")
    ;; `mixed`: the pack's image is of another evaluator than the pack's own (vs.c snap.of); no compile around that either
    (is (str/includes? c "if (!native_ok && w[0] && !packed_miss && !mixed) {")
        "no wasmtime compile around a pack miss, nor around an image of another evaluator")))

;; THE REPL'S START IMAGE SERVES EVERY DIRECTORY (John 2026-12-08: "When the upgrade is shown to be complete, _all_
;; fucking `vs ...` calls should be going at full speed." The Mac's upgrade had left the REPL building in the background).
;; The preparation step itself moves out of bin/vs into aot/vs.c (John 2026-12-08: "python and bash are illegal"; Agent A,
;; disp-1207/a-unbash): bin/vs stays as main has it.
(deftest the-repl-image-serves-every-directory
  (let [c (text "src/engine/aot/vs.c") r (text "src/repl/repl.vs")]
    (testing "repl_snap_dir hashes no working directory"
      (let [i (str/index-of c "static int repl_snap_dir(") j (when i (str/index-of c "sha_hex(&s, hex);" i))]
        (is (and i j))
        (is (str/includes? (subs c (or i 0) (or j 0)) "vs-repl-snap-v2"))
        (is (not (str/includes? (subs c (or i 0) (or j 0)) "sha_update(&s, CWD")))))
    (testing "the REPL reads the project after its snap point, never before it"
      (let [i-snap (str/index-of r "(repl-snap-point)\n") i-cp (str/index-of r "(rs/project-classpath)")]
        (is (and i-snap i-cp (< i-snap i-cp)))))))
