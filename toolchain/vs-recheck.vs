(ns vs-recheck
  "vs-recheck — `vs recheck`'s program, THE ONE FOREIGN STEP (docs/type-system/U6-vsm-model.md §2.7): Lean 4's own
   kernel re-checks what vs.vsm.kernel accepted.
     vs recheck [--ansatz] [--keep <dir>]
                                   exports the closure of what `vs prove` checks as lean4export NDJSON (vs.vsm.export),
                                   fetches the pinned Lean toolchain and replikativ/ansatz's tools/lean-replay by
                                   commit into the cache home (toolchain/recheck.pin; nothing enters the tree), builds
                                   the tool with lake, and runs Lean's kernel over the export. With --ansatz, ansatz's
                                   own Java kernel replays the same export too (vs.vsm.recheck/ansatz-build!,
                                   ansatz-replay!; it needs a JDK and the Clojure CLI). Prints
                                     VSM-RECHECK: declarations <n> axioms <names | none> lean accepted <n'> ansatz <accepted <n''> | skipped> export <sha256>
                                   and writes that line to build/vsm/recheck.log (gitignored), where `vs test` reads it:
                                   a test's module is run without the bridge, so it cannot spawn this verb (§7 Q8),
                                   and the export's sha256 binds the line to the export the tree's kernel writes now.
                                   Exit 0 iff every checker that ran accepted every exported declaration and no axiom
                                   is sorryAx.
                                   --keep <dir> leaves the export at <dir>/vsm.ndjson.
     vs recheck fetch              fetches and builds the pinned checkers, exporting nothing
     vs recheck pin <ansatz commit> [--hosts h1,h2,…]
                                   writes toolchain/recheck.pin: the Lean tag that commit's tools/lean-replay names
                                   and its commit, the lean4export rev its lake-manifest.json pins, and the sha256
                                   of Lean's release archive for each host (each one downloaded)
   Run by the front (`vs recheck …`) on the native launcher, the bridge on and `/` preopened: its first word the
   tree, then the words above. Exit 0 accepted · 1 a step failed or Lean refused (named) · 2 usage."
  (:require [clojure.string :as str]
            [vs.base.crypto :as crypto]
            [vs.main.fs :as fs]
            [vs.vsm.export :as x]
            [vs.vsm.kernel :as k]
            [vs.vsm.recheck :as rc]
            [vs.vsm.theorems :as thms]))

(defn- errln [& parts] (binding [*out* *err*] (println (apply str parts))))

(defn- cache-home [] (or (System/getenv "XDG_CACHE_HOME") (str (or (System/getenv "HOME") "") "/.cache")))

(defn- usage! []
  (errln "usage: vs recheck [--ansatz] [--keep <dir>] | vs recheck fetch | vs recheck pin <ansatz commit> [--hosts h1,h2,…]")
  2)

(defn- pin! [root words]
  (let [[commit & more] words
        hosts (cond (empty? more) rc/hosts
                    (and (= 2 (count more)) (= "--hosts" (first more))) (str/split (second more) #",")
                    :else nil)]
    (if (or (nil? commit) (nil? hosts))
      (usage!)
      (let [m (rc/make-pin! root (cache-home) commit hosts)]
        (println (str "recheck: wrote " rc/pin-file ": lean " (:tag (:lean m)) " " (:commit (:lean m)) ", "
                      (count (:archives m)) " archives, lean4export " (:lean4export m)))
        0))))

(defn- fetch! [root]
  (let [f (rc/fetch! (rc/read-pin root) (cache-home))]
    (println (str "recheck: " (:replay f)))
    0))

;; where `vs test` reads the last run's line (vsm_recheck_test.vs lean-accepts-the-export)
(def log-file "build/vsm/recheck.log")

(defn- recheck-lean! [root f r path keep ansatz-dir]
  (let [axioms (vec (sort (:axioms r)))
        sha (crypto/sha256-hex (fs/read-text path))
        l (rc/lean-replay! f path)
        ;; ansatz's kernel, when asked for: nil otherwise
        an (when (some? ansatz-dir) (rc/ansatz-replay! ansatz-dir path))
        an-ok? (or (nil? an) (and (= 0 (:exit an)) (= 0 (:errors an)) (= (:ok an) (:declarations r))))
        ok? (and (= 0 (:exit l)) (= (:accepted l) (:declarations r)) an-ok? (not (contains? (:axioms r) "sorryAx")))
        line (str "VSM-RECHECK: declarations " (:declarations r) " axioms " (if (empty? axioms) "none" (str/join "," axioms))
                  " lean accepted " (or (:accepted l) 0)
                  (if (nil? an) " ansatz skipped" (str " ansatz accepted " (or (:ok an) 0)))
                  " export " sha)]
    (when-not (= 0 (:exit l)) (errln "recheck: Lean refused the export (exit " (:exit l) "):\n" (:out l)))
    (when-not an-ok? (errln "recheck: ansatz's kernel refused the export (exit " (:exit an) "):\n" (:out an)))
    (println line)
    (fs/mkdirs (str root "/build/vsm"))
    (when-not (fs/write-file (str root "/" log-file) (str line "\n"))
      (errln "recheck: could not write " root "/" log-file))
    (when-not keep (fs/unlink path))
    (if ok? 0 1)))

(defn- recheck! [root {:keys [keep ansatz?]}]
  (let [env (thms/env)
        ;; everything the kernel accepted: the theorems' closure and the model around them
        roots (k/decl-names env)
        pin (rc/read-pin root)
        f (rc/fetch! pin (cache-home))
        dir (or keep (:dir f))
        path (str dir "/vsm.ndjson")
        _ (fs/mkdirs dir)
        r (x/write-ndjson! env roots path)
        same (x/same-env? env r (x/read-ndjson path))]
    (if-not (:ok? same)
      (do (errln "recheck: the export does not read back to the kernel's environment: wrote " (:declarations same)
                 ", read " (:read same) (if (seq (:differ same)) (str ", types differ: " (str/join " " (take 10 (:differ same)))) ""))
          (when-not keep (fs/unlink path))
          1)
      ;; ansatz's kernel is built before either checker runs, so a failed build refuses the run, named
      (recheck-lean! root f r path keep (when ansatz? (rc/ansatz-build! f (:commit (:lean-replay pin))))))))

(defn- flags
  "the words of a recheck run as {:keep <dir> | nil :ansatz? bool}, in any order; nil when a word is not one of them"
  [words]
  (loop [ws (seq words) m {:keep nil :ansatz? false}]
    (cond (nil? ws) m
          (= "--ansatz" (first ws)) (recur (next ws) (assoc m :ansatz? true))
          (and (= "--keep" (first ws)) (some? (second ws))) (recur (nnext ws) (assoc m :keep (second ws)))
          :else nil)))

(defn- run [args]
  (let [[root & words] args]
    (try
      (cond (nil? root) (usage!)
            (= "pin" (first words)) (pin! root (rest words))
            (= ["fetch"] (vec words)) (fetch! root)
            :else (let [fl (flags words)] (if (nil? fl) (usage!) (recheck! root fl))))
      (catch :default e
        (errln (ex-message e))
        1))))

(System/exit (run (vec *command-line-args*)))
