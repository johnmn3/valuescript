;; vs-test-timeout: 120
;; gaps: TS-UN.9
(ns un-mode-test
  "Unit N of docs/type-system/PLAN.md (§3a; John 2026-12-11: \"Let's make this a compile time flag option, so we can
   test the perf, later down the road, of both options.\"; docs/type-system/UN-one-number-system.md §2.4a): the
   overflow mode is a compile option, never an environment switch, and it is part of every key a compiled definition is
   served by, so code built under one mode is never served under the other.
   - It is parsed by the front (src/vs/main.vs) and reaches the compiler as a word of the builder's command line:
     `ovfthrow`, among the words of its `compile` and `session` verbs (build.vs ovf-words). boot.vs marks it once for
     the process, before the first form is read (ovf_mark: the Var 01 \"ovf\"), and the analyzer asks program-runtime's
     row for it (ovf-throw?: `__vs-long-overflow-throw?`). Not guest-env-args / guest-switches (build.vs), the
     System/getenv path U8 §1 measured not reaching the compiler.
   - THE FLAG DECIDES THE MODE, NEVER PROGRAM TEXT. This file's rows were restated twice. Its first draft pinned the
     launch word. N.2 pair 1 was built with a directive form instead, (--vs-long-overflow \"throw\"), which the
     front wrote first in the composed text and the analyzer obeyed wherever it stood — so any source file could put
     itself in throw mode: a per-file semantics marker of the language-namespace marker's shape, ruled never to exist (the
     coordinator's correction, 2026-12-11). The directive could not be made airtight by position (a default compile
     has no composed text in front of the user's first form, and a session's requests are raw text), and the session's
     per-definition cache needed the mode from boot.vs in any case, so the launch word was taken: one process, one
     mode, no atom, and the form is a compile error naming the flag, wherever it stands.
   - The keys: compile-file*'s flags (compile-cache-key hashes them), lib-stream-dir's keyed text, run-incremental's
     records-tree key, and the record itself: a throw record carries the line `overflow throw`, which is not a
     provenance line, so record-digest — and every stamp over it — differs; partition-set marks the other mode stale.
   - THE -e ENTRY never serves a line with an option it does not know (vs.c eval_slot), so neither -e slot is
     cross-served; the pack source key needs nothing (packs carry default-mode code only).
   Same source, two modes, two keys: the digest rows below build that directly from vs.toolchain.session.
   Red before the front change of N.2 item 5: no verb took --long-overflow and no key carried the mode. The digest,
   provenance, switch-list and eval_slot rows are pins that held before it and must keep holding.
   The same definition under both modes, its two answers and its two entries, and the refusals as a user meets them,
   are measured by running bin/vs: mode_keys.vs, beside this file (a test's host runs no child process)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.toolchain.session :as ses]))

(defn- text [p] (try (slurp p) (catch Exception _ "")))

(defn- region
  "the text of `src` from the first `start` to the next top-level form after it (\"\\n(\"), or \"\" without `start`"
  [src start]
  (let [i (str/index-of src start)]
    (if (nil? i)
      ""
      (let [j (str/index-of src "\n(" (+ i (count start)))]
        (subs src i (if (nil? j) (count src) j))))))

(defn- refusal
  "the message the analyzer refuses the first form of `src` with, or :analyzed"
  [src]
  (try (an/vs-analyze (jw/ir-nth (an/form-vec (rd/read-string-all src nil)) 0) (sc/sc-new) (sc/nsc-new nil) nil)
       :analyzed
       (catch :default e (if (string? e) e (str (ex-message e))))))

(def build (text "src/vs/main/build.vs"))
(def run (text "src/vs/main/run.vs"))

(deftest the-mode-is-a-compile-option-not-a-switch
  (is (str/includes? (text "src/vs/main.vs") "\"--long-overflow MODE\""))
  (testing "not one of the System/getenv switches (pins: true today)"
    (is (not (str/includes? (str/lower-case (region build "(defn guest-env-args")) "overflow")))
    (is (not (str/includes? (str/lower-case (region build "(def guest-switches")) "overflow")))))

(def boot (text "src/vs/kernel/wasm/boot.vs"))
(def analyzer (text "src/vs/analyzer.vs"))

(deftest the-mode-is-a-launch-word-of-the-compile
  (is (str/includes? boot "`ovfthrow`") "boot.vs names the word")
  (is (str/includes? boot "(wasm/defn- ovf_word_p [stg]") "and reads it from the command line")
  (is (= 1 (dec (count (str/split boot #"\(wasm/when \(ovf_word_p stg\) \(ovf_mark\)\)"))))
      "THE SESSION asks for the word and marks it at once: it reads nothing before")
  ;; `compile` asks before its source read, whose iovec and filestat reuse the argv pointer array. MEASURED before
  ;; (main 7a1a33a5e97's pair, 2026-12-16): this row counted the session's line twice, once for `compile`, whose arm
  ;; asked after the read, so the windowed compile's `compile pair w<S>:<C> ovfthrow …` (the word at argv[4]) compiled
  ;; in wrap: mode_keys 9 of 13 (UN §9)
  (testing "`compile` reads the word in $start before the first source read, and its arm marks from that reading"
    (let [s (str/index-of boot "(wasm/defn start {")
          w (when s (str/index-of boot "(wasm/set! ovfw (ovf_word_p stg))" s))
          rd (when s (str/index-of boot "wasi_snapshot_preview1/fd_read" s))]
      (is (and w rd (< w rd)) "the word is read before the source")
      (is (str/includes? boot "(wasm/when ovfw (ovf_mark))") "the compile arm marks from it")))
  (is (str/includes? (text "src/vs/kernel/wasm/program_runtime.vs") "\"prog:__vs-long-overflow-throw?\"")
      "program-runtime answers the mark")
  (is (str/includes? (region analyzer "(defn ovf-throw?") "(__vs-long-overflow-throw?)") "the analyzer asks the row")
  (testing "every builder command line that compiles a program takes the word"
    (is (<= 3 (dec (count (str/split build #"\(ovf-words ctx\)")))) "the session, a window, the whole compile")
    (is (str/includes? (text "src/vs/main/test.vs") "(b/ovf-words ctx)"))
    (is (str/includes? (region run "(defn- inc-harvest!") "(b/ovf-words ctx)") "THE INCREMENTAL RUN's harvest session")))

(deftest no-program-text-sets-the-mode
  (testing "nothing in the analyzer holds a mode: no atom, no form that sets one"
    (is (not (str/includes? analyzer "(def long-overflow-throw")))
    (is (not (str/includes? analyzer "ovf-directive!")))
    (is (not (str/includes? (region analyzer "(defn ovf-throw?") "deref"))))
  (testing "the front writes no form for it"
    (is (not (str/includes? build "\"(--vs-long-overflow")))
    (is (not (str/includes? build "ovf-directive")))
    (is (not (str/includes? run "ovf-directive"))))
  (testing "the form an early build read is a compile error naming the flag, wherever it stands"
    (is (str/includes? (refusal "(--vs-long-overflow \"throw\")") "--long-overflow wrap|throw"))
    (is (str/includes? (refusal "(--vs-long-overflow \"wrap\")") "--long-overflow wrap|throw"))
    (is (str/includes? (refusal "(do (--vs-long-overflow \"throw\") 1)") "--long-overflow wrap|throw"))
    (is (str/includes? (refusal "(defn f [x] (--vs-long-overflow \"throw\") (+ x 1))") "--long-overflow wrap|throw"))
    (is (= :analyzed (refusal "(defn f [x] (+ x 1))")) "a pin: the helper answers :analyzed for a form that compiles")))

(deftest the-compile-key-carries-the-mode
  (let [cf (region build "(defn- compile-file*")]
    (is (str/includes? cf ":long-overflow") "compile-file*'s flags map, which compile-cache-key hashes"))
  (is (str/includes? (region build "(defn compile-cache-key") "flags ") "the flags are in the key (a pin)"))

(deftest the-library-stream-key-carries-it
  (is (str/includes? (region build "(defn lib-stream-dir") "ovf=")))

(deftest the-incremental-run-key-carries-it
  (let [ri (region run "(defn- run-incremental")]
    (is (str/includes? ri "run-records") "a pin: the records tree is still keyed here")
    (is (str/includes? ri "long-overflow") "the mode joins the records tree's key")))

(deftest a-throw-record-differs-in-its-digest
  ;; same source, two modes -> two digests, so no stamp made against one is fresh against the other
  (let [base "kind fn\nsource src/p.vs 1 3\nlayout k1\nminter m1\n"
        thrown (str base "overflow throw\n")]
    (is (not= (ses/record-digest base) (ses/record-digest thrown)))
    (is (= (ses/record-digest base) (ses/record-digest (str/replace base "minter m1" "minter m2")))
        "a pin: a provenance line is outside the digest")
    (is (not (some (fn [p] (str/starts-with? p "overflow")) ses/provenance))
        "the mode line is never made a provenance line")))

(deftest a-record-of-the-other-mode-is-stale
  (is (str/includes? (region (text "src/vs/toolchain/session.vs") "(defn partition-set") "overflow ")))

(deftest the-e-entry-never-serves-an-option
  ;; a pin: eval_slot answers -1 (the front's) for any word after the form but -q / --quiet
  (let [es (region (text "src/engine/aot/vs.c") "static int eval_slot")]
    (is (str/includes? es "if (strcmp(argv[i], \"-q\") && strcmp(argv[i], \"--quiet\")) return -1;"))))

;; The first draft of this row pinned a second leg in scripts/tier3. That file is bash, and no bash is added to the
;; tree (CLAUDE.md, John 2026-11-23 and 2026-12-08), so tier 3's second run of the suite is the command the maintenance
;; page names, read by its own summary line (src/vs/main/test.vs writes ` long-overflow=throw` on it); the leg joins
;; the tier when the tier is ported to .vs (UN §9, N.2 item 5).
(deftest the-suite-runs-under-both-modes
  (is (str/includes? (text "docs/maintenance.md") "bin/vs test --long-overflow throw"))
  (is (str/includes? (text "src/vs/main/test.vs") "\" long-overflow=throw\"")
      "the throw run's summary line names its mode")
  (is (str/includes? (text "src/vs/main.vs") "--rebank banks the default mode's suite")
      "a throw run is never banked as the suite's receipt"))
