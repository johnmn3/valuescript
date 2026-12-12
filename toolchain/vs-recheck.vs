(ns vs-recheck
  "vs-recheck — `vs recheck`'s program, THE ONE FOREIGN STEP (docs/type-system/U6-vsm-model.md §2.7): Lean 4's own
   kernel re-checks what vs.vsm.kernel accepted.
     vs recheck [--keep <dir>]     exports the closure of what `vs prove` checks as lean4export NDJSON (vs.vsm.export),
                                   fetches the pinned Lean toolchain and replikativ/ansatz's tools/lean-replay by
                                   commit into the cache home (toolchain/recheck.pin; nothing enters the tree), builds
                                   the tool with lake, and runs Lean's kernel over the export. Prints
                                     VSM-RECHECK: declarations <n> axioms <names | none> lean accepted <n'> ansatz skipped
                                   Exit 0 iff Lean accepted every exported declaration and no axiom is sorryAx.
                                   --keep <dir> leaves the export at <dir>/vsm.ndjson.
     vs recheck fetch              fetches and builds the pinned checkers, exporting nothing
     vs recheck pin <ansatz commit> [--hosts h1,h2,…]
                                   writes toolchain/recheck.pin: the Lean tag that commit's tools/lean-replay names
                                   and its commit, the lean4export rev its lake-manifest.json pins, and the sha256
                                   of Lean's release archive for each host (each one downloaded)
   Run by the front (`vs recheck …`) on the native launcher, the bridge on and `/` preopened: its first word the
   tree, then the words above. Exit 0 accepted · 1 a step failed or Lean refused (named) · 2 usage."
  (:require [clojure.string :as str]
            [vs.main.fs :as fs]
            [vs.vsm.export :as x]
            [vs.vsm.kernel :as k]
            [vs.vsm.recheck :as rc]
            [vs.vsm.theorems :as thms]))

(defn- errln [& parts] (binding [*out* *err*] (println (apply str parts))))

(defn- cache-home [] (or (System/getenv "XDG_CACHE_HOME") (str (or (System/getenv "HOME") "") "/.cache")))

(defn- usage! []
  (errln "usage: vs recheck [--keep <dir>] | vs recheck fetch | vs recheck pin <ansatz commit> [--hosts h1,h2,…]")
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

(defn- recheck! [root keep]
  (let [env (thms/env)
        ;; everything the kernel accepted: the theorems' closure and the model around them
        roots (k/decl-names env)
        pin (rc/read-pin root)
        f (rc/fetch! pin (cache-home))
        dir (or keep (:dir f))
        path (str dir "/vsm.ndjson")
        _ (fs/mkdirs dir)
        r (x/write-ndjson! env roots path)
        axioms (vec (sort (:axioms r)))
        l (rc/lean-replay! f path)
        ok? (and (= 0 (:exit l)) (= (:accepted l) (:declarations r)) (not (contains? (:axioms r) "sorryAx")))]
    (when-not (= 0 (:exit l)) (errln "recheck: Lean refused the export (exit " (:exit l) "):\n" (:out l)))
    (println (str "VSM-RECHECK: declarations " (:declarations r) " axioms " (if (empty? axioms) "none" (str/join "," axioms))
                  " lean accepted " (or (:accepted l) 0) " ansatz skipped"))
    (when-not keep (fs/unlink path))
    (if ok? 0 1)))

(defn- run [args]
  (let [[root & words] args]
    (try
      (cond (nil? root) (usage!)
            (empty? words) (recheck! root nil)
            (= "pin" (first words)) (pin! root (rest words))
            (and (= ["fetch"] (vec words))) (fetch! root)
            (and (= 2 (count words)) (= "--keep" (first words))) (recheck! root (second words))
            :else (usage!))
      (catch :default e
        (errln (ex-message e))
        1))))

(System/exit (run (vec *command-line-args*)))
