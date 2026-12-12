;; vs-test-timeout: 600
;; gaps: TS-UN.2
(ns un-no-marker-test
  "Unit N of docs/type-system/PLAN.md (§3a's done bar; docs/type-system/UN-one-number-system.md §3 N.6, §4): no
   tracked source file carries the language-namespace marker, the committed front seed does not, the docs outside the
   plan's own folders do not name it, and the three ns_marker tests are retired. John, 2026-12-11: \"No, we're not going
   to have a language where [the marker] is in some place somewhere.\" (the marker's spelling elided: this file must
   not carry it)
   The file list is git's own: .git/index (version 2 here), read with slurp and .charCodeAt, which read bytes in every
   namespace (docs/semantics.md §Strings). The test runner has no process family, so it cannot run `git ls-files`; a
   committed list would go stale; a walk of the tree would read untracked build outputs (src/engine/aot/out/). Another
   index version fails by name rather than be guessed at. The marker's text is built at run time, so this file does not
   carry it.
   Red: 738 tracked files carried the text (git grep -l, 2026-12-11 11:16 AM ET); 133 at ts/unit-n-n4 763d46b3d
   (2026-12-12 3:12 AM ET), seven of them the declared exemptions below."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(def key-text (str ":vs" "/lang"))                     ;; the keyword, in any spelling of the attr-map
(def form-text (str "{" key-text " true}"))

(defn- u8 [s i] (.charCodeAt s i))
(defn- be32 [s i] (+ (* (u8 s i) 16777216) (* (u8 s (+ i 1)) 65536) (* (u8 s (+ i 2)) 256) (u8 s (+ i 3))))

(defn index-version [] (let [s (slurp ".git/index")] (be32 s 4)))

(defn tracked-paths
  "every path in .git/index (version 2: a 62-byte entry head, the path, 1–8 NULs to a multiple of 8)"
  []
  (let [s (slurp ".git/index")
        n (be32 s 8)]
    (loop [k 0 off 12 acc (transient [])]
      (if (< k n)
        (let [flags (+ (* (u8 s (+ off 60)) 256) (u8 s (+ off 61)))
              len (bit-and flags 4095)
              len (if (< len 4095) len (loop [j (+ off 62)] (if (= 0 (u8 s j)) (- j off 62) (recur (inc j)))))
              p (.slice s (+ off 62) (+ off 62 len))]
          (recur (inc k) (+ off (* 8 (quot (+ 62 len 8) 8))) (conj! acc p)))
        (persistent! acc)))))

(defn- ext [p] (let [b (subs p (inc (or (str/last-index-of p "/") -1)))
                     d (str/last-index-of b ".")]
                 (if d (subs b (inc d)) "")))
(def source-exts #{"vs" "clj" "cljc" "cljs" "edn" "py" "sh"})
(defn source-path? [p]
  (and (not (str/starts-with? p "records/"))
       (or (contains? source-exts (ext p))
           (and (= "" (ext p))
                (some #(str/starts-with? p %) ["scripts/" "toolchain/" "bin/" "test/"])))))
(defn doc-path? [p]
  (and (= "md" (ext p))
       (not (str/starts-with? p "docs/type-system/"))
       (not (str/starts-with? p "docs/receipts/"))))
(defn carriers [pred needle]
  (vec (filter (fn [p] (str/includes? (slurp p) needle)) (filter pred (tracked-paths)))))

(def ev "bazel/rules_vs/docs/evidence/venue-w3/bin/src/mini/")
(def sandbox-receipt
  "sandbox receipt: a file bazel staged for the venue-w3 run, recorded as it was (stripping it rewrites the evidence)")
(def oracle-input "oracle input pinned in toolchain/fixtures/linktools/FIXTURES.sha256 (stripping it changes the pin)")

(def exempt
  "THE DECLARED EXEMPTIONS: the tracked files that keep the marker because they record what was, each with its reason
   (the coordinator's ruling, 2026-12-12 3:02 AM ET, mailbox out/un.md). An unlisted carrier fails; so does a listed
   file that is no longer tracked or no longer carries it (a stale entry). A generated file is no exemption:
   vendor/cohost's vs_core_fns.vs carries no marker, and a regeneration that puts it back fails here."
  {(str ev "mini.app.vs_inputs/external/rules_vs+/tools/worker.vs") sandbox-receipt
   (str ev "mini.app.vs_inputs/src/mini/app.vs") sandbox-receipt
   (str ev "mini.core.vs_inputs/external/rules_vs+/tools/worker.vs") sandbox-receipt
   (str ev "mini.unused.vs_inputs/external/rules_vs+/tools/worker.vs") sandbox-receipt
   (str ev "mini.unused.vs_inputs/src/mini/unused.vs") sandbox-receipt
   "toolchain/fixtures/linktools/src/declared.vs" oracle-input
   "toolchain/fixtures/linktools/src/retyped.vs" oracle-input})

(deftest the-index-is-readable
  (is (= 2 (index-version)) "the walk below reads index version 2 only")
  (is (some #(= % "src/vs/analyzer.vs") (tracked-paths))))

(deftest no-source-file-carries-the-marker
  (is (= [] (vec (remove #(contains? exempt %) (carriers source-path? key-text))))))

(deftest every-exemption-is-current
  (let [tracked (set (tracked-paths))]
    (doseq [[p why] exempt]
      (is (contains? tracked p) (str "stale exemption, no longer tracked: " p))
      (is (and (contains? tracked p) (str/includes? (slurp p) key-text))
          (str "stale exemption, no longer carries the marker: " p " (" why ")")))))

(deftest docs-outside-the-plan-do-not-name-it
  (is (= [] (carriers doc-path? key-text))))

(deftest the-front-seed-does-not-carry-it
  ;; compose.vs's literal is compiled into the committed front (src/vs/main/front.wasm, 2026-12-11)
  (is (not (str/includes? (slurp "src/vs/main/front.wasm") form-text))))

(deftest the-ns-marker-tests-are-retired
  ;; retired in N.6's commit, which says why; their Clojure-model rows live on in un_semantics_test.vs
  (doseq [p ["test/vs/ns_marker_opt_in_test.vs" "test/vs/ns_marker_clojure_prefix_test.vs"
             "test/vs/ns_marker_js_prefix_test.vs"]]
    (is (not (some #(= % p) (tracked-paths))) p)))
