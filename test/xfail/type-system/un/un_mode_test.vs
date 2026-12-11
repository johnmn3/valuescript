;; vs-test-timeout: 120
;; gaps: TS-UN.9
(ns un-mode-test
  "Unit N of docs/type-system/PLAN.md (§3a; John 2026-12-11: \"Let's make this a compile time flag option, so we can
   test the perf, later down the road, of both options.\"; docs/type-system/UN-one-number-system.md §2.4a): the
   overflow mode is a compile option, never an environment switch, and it is part of every key a compiled definition is
   served by, so code built under one mode is never served under the other.
   - It is parsed by the front (src/vs/main.vs) and reaches the compiler in the text it compiles: the front writes the
     directive form (--vs-long-overflow \"throw\") first, and the analyzer reads it beside the dialect directive
     (analyzer.vs ovf-directive!). Not guest-env-args / guest-switches (build.vs), the System/getenv path U8 §1 measured
     not reaching the compiler. (AS BUILT, UN §9 N.2: the first draft of this file pinned a session launch word,
     boot.vs `ovfthrow`; the directive needs no boot.vs change, and a compile reads its mode from the text its key is
     computed over. The row below was restated with that paragraph as its reason.)
   - The keys: compile-file*'s flags (compile-cache-key hashes them), lib-stream-dir's keyed text, run-incremental's
     records-tree key, and the record itself: a throw record carries the line `overflow throw`, which is not a
     provenance line, so record-digest — and every stamp over it — differs; partition-set marks the other mode stale.
   - THE -e ENTRY never serves a line with an option it does not know (vs.c eval_slot), so neither -e slot is
     cross-served; the pack source key needs nothing (packs carry default-mode code only).
   Same source, two modes, two keys: the digest rows below build that directly from vs.toolchain.session.
   Red before the front change of N.2 item 5: no verb took --long-overflow and no key carried the mode. The digest,
   provenance, switch-list and eval_slot rows are pins that held before it and must keep holding."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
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

(def build (text "src/vs/main/build.vs"))
(def run (text "src/vs/main/run.vs"))

(deftest the-mode-is-a-compile-option-not-a-switch
  (is (str/includes? (text "src/vs/main.vs") "\"--long-overflow MODE\""))
  (testing "not one of the System/getenv switches (pins: true today)"
    (is (not (str/includes? (str/lower-case (region build "(defn guest-env-args")) "overflow")))
    (is (not (str/includes? (str/lower-case (region build "(def guest-switches")) "overflow")))))

(deftest the-mode-reaches-the-compiler-in-its-text
  (is (str/includes? (text "src/vs/analyzer.vs") "\"--vs-long-overflow\"")
      "the analyzer reads the directive form, as it reads the dialect's")
  (is (str/includes? build "(--vs-long-overflow ") "the front writes it first in the text of a throw compile"))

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
