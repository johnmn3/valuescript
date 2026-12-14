(ns corpus-lists-agree-test
  "The corpus — the files the artifact is compiled from — is written down in eleven lists (records.vs corpus-order, the harvest's corpus-order in toolchain/vs-build.vs (names without .vs; a corpus file it leaves out is never harvested: no record, no function in the pair, U7 step 5 found it),
   vs-build.vs corpus and universe, bake.vs def-literal-sources, corpus.vs files, manifest.vs ns-file and corpus, and
   the CORPUS= lines of scripts/check-artifact-freshness, toolchain/byform-land and toolchain/chain). They must agree,
   file for file and in order: a corpus file one list leaves out is compiled by one tool and missed by another (U7 step
   5, the coordinator's ruling 2026-12-13 12:08 AM ET). Each list is read from its source text, each path normalized to
   src/vs/<path>; every list must equal records.vs's."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(def ^:private sh-prefix (str "$" "{P}"))   ;; the shell scripts' path prefix variable, as written

(defn- block [path open close]   ;; the text of path from open to the first close after it
  (let [s (slurp path) i (str/index-of s open)]
    (when i (subs s i (+ (str/index-of s close i) (count close))))))

(defn- norm [p]
  (let [p (cond (str/starts-with? p sh-prefix) (subs p (count sh-prefix)) (str/starts-with? p "vs/src/") (subs p 3) :else p)]
    (if (str/starts-with? p "src/vs/") p (str "src/vs/" p))))

(defn- vs-list [path open close]
  (when-let [b (block path open close)] (mapv (fn [m] (norm (second m))) (re-seq #"\"([^\" ]+\.vs)\"" b))))

(defn- sh-list [path]
  (let [l (first (filter (fn [l] (str/starts-with? l "CORPUS=\"")) (str/split-lines (slurp path))))]
    (when l (mapv norm (remove str/blank? (str/split (subs l 8 (str/last-index-of l "\"")) #"\s+"))))))

(def lists
  {"records.vs corpus-order" (vs-list "src/vs/toolchain/records.vs" "(def ^:private corpus-order" "])")
   "vs-build.vs corpus" (vs-list "toolchain/vs-build.vs" "(def corpus\n  (mapv" "]))")
   "vs-build.vs corpus-order (the harvest's)" (when-let [b (block "toolchain/vs-build.vs" "(def corpus-order [" "])")] (mapv (fn [m] (str "src/vs/" (second m) ".vs")) (re-seq #"\"([^\" ]+)\"" b)))
   "vs-build.vs universe" (vs-list "toolchain/vs-build.vs" "(def universe\n" "])")
   "bake.vs def-literal-sources" (vs-list "src/vs/toolchain/bake.vs" "(def def-literal-sources" "])")
   "corpus.vs files" (vs-list "src/vs/toolchain/corpus.vs" "(def files\n" "]])")
   "manifest.vs ns-file" (vs-list "src/vs/toolchain/manifest.vs" "(def ns-file\n" "]])")
   "manifest.vs corpus" (vs-list "src/vs/toolchain/manifest.vs" "(def corpus\n" "])")
   "check-artifact-freshness" (sh-list "scripts/check-artifact-freshness")
   "byform-land" (sh-list "toolchain/byform-land")
   "chain" (sh-list "toolchain/chain")})

(deftest every-list-is-found
  (doseq [[k v] lists] (is (seq v) (str k ": no list read"))))

(deftest every-list-equals-records-corpus-order
  (let [ref (get lists "records.vs corpus-order")]
    (is (= "src/vs/reader.vs" (first ref)))
    (is (some #{"src/vs/cost/infer.vs"} ref))
    (doseq [[k v] lists] (is (= ref v) (str k " differs from records.vs corpus-order")))))
