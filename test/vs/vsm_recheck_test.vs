;; vs-test-timeout: 1800
;; gaps: TS-U6.8
(ns vsm-recheck-test
  "U6 steps 2 and 9 (docs/type-system/U6-vsm-model.md §2.7, §2.8): the one foreign step. `vs recheck` exports the
   checked theorems as lean4export NDJSON 3.1.0 (vs.vsm.export), reads the file back and refuses to go on unless it is
   the kernel's environment declaration for declaration, fetches the pinned Lean toolchain and ansatz's
   tools/lean-replay by commit (toolchain/recheck.pin) into the cache home, and runs Lean's kernel over the export —
   an implementation that shares no code with VS. NEGATIVE: an export holding sorryAx fails the verb. A test's module
   runs without the bridge (§7 Q8, measured 2026-12-11), so Lean's verdict is read from the line the verb's last run
   wrote to build/vsm/recheck.log, bound by the export's sha256 to the export this tree's kernel writes now."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.base.crypto :as crypto]
            [vs.main.fs :as fs]
            [vs.vsm.export :as x]
            [vs.vsm.kernel :as k]
            [vs.vsm.theorems :as thms]))

(def ansatz-commit "1611f9a4c1705ad8c74dc96625c74a683ed25a72")
(def lean4export-rev "15f6055e299ad5b89345e533cc2192f4cc00f659")

(defn- pin-line
  "the words of the line of toolchain/recheck.pin whose first word is `k`"
  [k]
  (some (fn [l] (let [ws (str/split (str/trim l) #"\s+")] (when (= (first ws) k) ws)))
        (str/split-lines (fs/read-text "toolchain/recheck.pin"))))

;; written in the working directory and deleted by the deftest that wrote it (no build output stays in the tree)
(def export-path "recheck-test-closure.ndjson")
(defn- rm-export! [] (.delete (java.io.File. export-path)))

;; ── the pins (green at step 2)
(deftest the-pin-names-the-commits
  (is (fs/file? "toolchain/recheck.pin"))
  (is (= ["lean-replay" ansatz-commit "tools/lean-replay"] (pin-line "lean-replay"))
      "ansatz is fetched by commit, and only its Lean tool is built")
  (is (= "v4.33.1" (second (pin-line "lean"))) "tools/lean-replay/lean-toolchain at that commit")
  (is (= 40 (count (nth (pin-line "lean") 2 ""))) "the tag's commit, in full")
  (is (= ["lean4export" lean4export-rev] (pin-line "lean4export")) "tools/lean-replay/lake-manifest.json's rev"))

;; ── the export (green at step 9)
(deftest the-export-reads-back-to-the-kernels-environment
  (let [env (thms/env)
        r (x/write-ndjson! env (thms/theorem-names) export-path)
        back (x/read-ndjson export-path)]
    (is (pos? (:declarations r)))
    (is (= (:declarations r) (count (:decls back))))
    (doseq [d (:decls back)]
      (testing (:name d)
        (is (k/defeq? env (:type d) (k/infer env [:const (:name d) (mapv (fn [u] [:param u]) (:levels d))]))
            "each declaration's type is the kernel's")))
    (rm-export!)))

(deftest the-export-has-no-sorryax
  (let [r (x/write-ndjson! (thms/env) (thms/theorem-names) export-path)]
    (is (not (contains? (:axioms r) "sorryAx")) "every group proved before Lean is asked")
    (is (empty? (:axioms r)) "the prelude declares no axiom (§2.2)")
    (rm-export!)))

;; ── Lean's kernel (green at step 9). `vs test` starts a test's module without the bridge: test-one (src/vs/main/test.vs)
;; runs it with no `--host`, and vs-load.c announces VS_HOST_OPS (proc, net, fetch, timer, sql) only under `--host`. So
;; this deftest cannot spawn `bin/vs recheck` (§7 Q8; MEASURED 2026-12-11 9:07 PM ET: the skeleton's h/proc-run walled the
;; file, `WALLED(run: form 953 … no host serves op family :proc)`). As §7 Q8 recommends, it reads the VSM-RECHECK: line
;; the verb's last run wrote to build/vsm/recheck.log; the line names the sha256 of the export Lean read, and this
;; deftest writes the export the tree's kernel gives now (the verb's roots: every declaration) and requires the same
;; digest, so a log of another export fails.
(def recheck-log "build/vsm/recheck.log")

(deftest lean-accepts-the-export
  (let [env (thms/env)
        _ (x/write-ndjson! env (k/decl-names env) export-path)
        sha (crypto/sha256-hex (fs/read-text export-path))
        _ (rm-export!)
        text (fs/read-text recheck-log)
        line (when text (some #(when (str/starts-with? % "VSM-RECHECK:") %) (str/split-lines text)))]
    (is (some? line) (str recheck-log " holds the VSM-RECHECK: line of a `bin/vs recheck` run"))
    (when line
      (let [[_ n] (re-find #"declarations (\d+)" line)
            [_ acc] (re-find #"lean accepted (\d+)" line)
            [_ ex] (re-find #"export ([0-9a-f]{64})" line)]
        (is (= sha ex) "the line is of the export this tree's kernel writes now")
        (is (some? n))
        (is (= n acc) "Lean accepted every exported declaration")
        (is (not (str/includes? line "sorryAx")))))))
