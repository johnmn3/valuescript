;; gaps: TS-U6.11
(ns vsm-vendor-test
  "U6 step 2 (docs/type-system/U6-vsm-model.md §0, §2.1, §2.7): NEGATIVE — nothing of L3 is vendored or foreign. John,
   2026-12-11 (PLAN §7): 'This is to be built in VS. I'm okay with using lean and foreign bits for that check step. But
   otherwise all of our stuff is built in VS.' So: ansatz is not vendored (it is the design reference; vs recheck
   fetches it by commit into the cache home, never into the tree), src/vs/vsm/ holds only .vs, no VsM file carries
   the namespace marker (PLAN §3a: one number semantics), no bash or Python file serves VsM, and only vs.vsm.recheck — the
   one foreign step — spawns a process. Red today: src/vs/vsm/ does not exist, so the listing deftests fail first."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]))

(defn- exists? [p] (.exists (java.io.File. p)))

(defn- vsm-files
  "the names under src/vs/vsm/ (nil when the directory cannot be listed)"
  []
  (fs/list-names "src/vs/vsm"))

(defn- ns-form-text
  "the first 2,000 characters of a file, which hold its ns form"
  [p]
  (let [t (fs/read-text p)] (subs t 0 (min (count t) 2000))))

(deftest ansatz-is-not-vendored
  (is (not (exists? "vendor/ansatz")) "ansatz is fetched by vs recheck into the cache home, never vendored")
  (is (not (str/includes? (fs/read-text "deps.edn") "replikativ/ansatz")) "deps.edn names no ansatz entry"))

(deftest no-clj-or-jvm-source-in-vsm
  (let [names (vsm-files)]
    (is (seq names) "src/vs/vsm/ exists and holds the model, the checker and the tooling")
    (doseq [n names]
      (testing n (is (str/ends-with? n ".vs")))))
  (is (not (exists? "src/vsm")) "no JVM project beside the language"))

(deftest no-vsm-file-carries-the-marker
  (doseq [n (vsm-files)]
    (testing n
      (is (not (str/includes? (ns-form-text (str "src/vs/vsm/" n)) (str ":vs" "/lang"))) "one number semantics, PLAN §3a"))))

(deftest no-bash-or-python-for-vsm
  ;; CLAUDE.md: "No bash or Python in the pipeline"; the verbs' programs are toolchain/vs-prove.vs, toolchain/vs-recheck.vs
  (doseq [d ["scripts" "toolchain" "bin"]
          n (or (fs/list-names d) [])
          :when (or (str/includes? n "vsm") (str/includes? n "prove") (str/includes? n "recheck"))]
    (testing (str d "/" n)
      (is (or (str/ends-with? n ".vs") (str/ends-with? n ".pin")) "a .vs program or a pin file, nothing else"))))

(deftest only-the-recheck-spawns
  ;; the foreign step is one namespace; the checker, the model and the translator spawn nothing
  (doseq [n (vsm-files)
          :when (not= n "recheck.vs")]
    (testing n
      (let [t (fs/read-text (str "src/vs/vsm/" n))]
        (is (not (str/includes? t "proc-run")))
        (is (not (str/includes? t "proc-spawn")))))))
