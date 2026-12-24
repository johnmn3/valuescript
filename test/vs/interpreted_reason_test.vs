(ns interpreted-reason-test
  "A NEW DEFINITION IS COMPILED, AND A LINE THAT IS NOT SAYS WHY. John 2026-12-23, after a `vs -e` with a new fib ran
   interpreted at every run on his Mac: ignore unrelated edits, say why a line runs interpreted, retry once the cause is
   fixed. The behaviour is measured on a fresh clone by aot/test/define-e.c (gate-fresh-clone.sh runs it on every
   pack); this test holds the pieces of the source it rests on, without an engine build:

   1. the clean check asks about the files a compile reads (COMPILE_READS), not the whole tree, and every source of the
      front is among them, so narrowing it cannot serve code built from an edited file;
   2. every way tier_build gives up says why, but the caller's own switch;
   3. a failed build is remembered with what it depended on (tier_sig), and vs-aot marks a module as failed for good
      only when the emitter refused the module (module_refused)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]))

(defn- text [p] (if (fs/file? p) (fs/read-text p) ""))
(defn- between
  "the text of s from `a` up to the next `b`, or \"\""
  [s a b]
  (let [i (str/index-of s a) j (when i (str/index-of s b i))]
    (if (and i j) (subs s i j) "")))
(defn- c-list
  "the strings of the C array `nm`"
  [c nm]
  (mapv second (re-seq #"\"([^\"]+)\"" (between c (str "static const char *const " nm "[]") "0};"))))

(deftest the-clean-check-asks-about-what-a-compile-reads
  (let [c (text "src/engine/aot/vs.c") reads (c-list c "COMPILE_READS") snap (c-list c "SNAP_READS")]
    (is (= ["src/vs" "vendor" "toolchain/eve-closure.txt" "scripts/eval-render.vs" "deps.edn"] reads))
    (is (every? (set snap) reads) "the start images read everything a compile reads, and their own sources")
    (is (not (str/includes? c "\"--quiet\", \"HEAD\", \"--\", 0}")) "no clean check over the whole tree")
    (testing "every source of the front is under one of them"
      (let [srcs (keep (fn [l] (second (str/split (str/trim l) #" +"))) (str/split-lines (text "src/vs/main/front.sources")))]
        (is (pos? (count srcs)))
        (is (= [] (vec (remove (fn [p] (some (fn [r] (or (= p r) (str/starts-with? p (str r "/")))) reads)) srcs))))))))

(deftest every-interpreted-line-says-why
  (let [c (text "src/engine/aot/vs.c")
        b (between c "static int tier_build(" "int lk = tier_lock(glock, 1);")]
    (testing "said before the line runs, on a terminal or not"
      (is (str/includes? c "if (edefs && TIER_WHY[0]) fprintf(stderr, \"vs: this line's definitions run interpreted, which is slow: %s.\\n\", TIER_WHY);")))
    (testing "the one silent return: the caller's own switch (VS_E_TIER=0)"
      (is (str/includes? b "if ((x && !strcmp(x, \"0\")) || !self_aot || !*self_aot) return 0;")))
    (is (<= 7 (dec (count (str/split b #"tier_why[(]")))) "a reason at every other return")))

(deftest a-failure-ends-with-its-cause
  (let [c (text "src/engine/aot/vs.c") a (text "src/engine/aot/vs-aot.c")]
    (is (str/includes? c "if (strcmp(was, sig)) return 0;"))
    (testing "a nearly full disk is named, with what it has left, and is part of the cause"
      (is (str/includes? c "the disk the caches are on has %llu MB free, too little for a compile"))
      (is (str/includes? c "int full = TIER_FREE_MB < TIER_DISK_MB;")))
    (is (str/includes? a "if (!refused) snprintf(failed, sizeof failed, \"%s.tools\", keydir);"))
    (is (str/includes? a "exists(failed) && module_refused(failed)"))))
