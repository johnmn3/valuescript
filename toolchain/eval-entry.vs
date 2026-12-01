;; eval-entry.vs — THE -e ENTRY ON THE LEG, its build tooling: what bin/vs runs on a miss of a warm `vs -e '<form>'` on a
;; tree whose native front is not built (a fresh clone: no spike/chicory-selfhost/aot/out), where every other `vs` is
;; scripts/vs-wasm-leg --cli.
;;
;;   eval-entry <tooldir> <slot> <form>   (on wasmtime: -S inherit-env=y --dir /::/; VSROOT and PWD in the environment)
;;
;; FRESHNESS IS THE COMMIT (John 9:54 PM ET 2026-11-30): bin/vs keys an entry by the tree's commit, the working
;; directory, the form and the switches, and runs a kept one with no check; a new commit is a miss, and this tool — built
;; for an earlier commit (John 9:55 PM ET: "the old build would build the new build") — makes the new commit's entry:
;;  1. ITSELF FIRST: <tooldir>/eval-entry.sources (`<sha256> <path under the tree>` a line, vs.c's front.sources) names
;;     the sources this tool was compiled from; when one differs the tool is stale for this tree: exit 75. bin/vs runs
;;     THE SEED first — toolchain/eval-entry.wasm and its eval-entry.sources, committed as src/vs/main/front.wasm is
;;     (coordinator 10:31 PM ET: a cold miss compiled this tool through the leg on every fresh clone) — then the copy
;;     in <cache>/vs/run-e-leg/tool, and only when both are stale compiles one there with the leg. Absent (just
;;     compiled): written. Re-minting the seed: delete toolchain/eval-entry.sources, `bin/vs compile
;;     toolchain/eval-entry.vs -o toolchain/eval-entry.wasm`, and run it once with toolchain as <tooldir>.
;;  2. ADOPT (vs.c adopt / sibling_adopt, the same law at this producer): <slot>'s siblings are the same key's entries at
;;     other commits; one whose `sources` are this commit's, byte for byte, IS this commit's entry — its e.wasm and
;;     e.cwasm are copied into <slot> (its commit in <slot>/adopted), and nothing compiles (a commit that touched none
;;     of the form's sources).
;;  3. Else <slot>/e.vs — the program -e compiles: the form through vs.main.read/eval-source (the EVAL CONTRACT, the port
;;     of the leg's eval_source and last_form) — and <slot>/sources: the builder, the core and its index,
;;     scripts/eval-render.vs, the leg, bin/vs and the form's library chain, hashed. bin/vs compiles e.vs with the leg's
;;     own `compile` verb (a WASI tool starts no process).
;; Exit 0; else 1 with the reason on stderr, and bin/vs runs the leg, keeping nothing — so too for a form THE REPL MODE
;; could take (VS_REPL=1, or :vs/repl in the form), whose compose this does not follow.
;; It requires vs.main.read, vs.main.compose and vs.main.fs alone (clojure.string beneath): MEASURED before, the same
;; tool requiring vs.main and vs.main.run took 12m37s to compile (load ~33), the cost of a machine's first -e.
;; Provenance: John 7:06 PM ET 2026-11-30 (a fresh clone's warm `bin/vs -e "(+ 1 2 3)"`: 2.3-2.6 s on his Mac, every
;; time); coordinator 7:53 PM ET broadcast (the gate: a fresh clone, no aot/out, no user cc, the second `vs -e` <= 50 ms;
;; the leg frozen); John 9:54 / 9:55 PM ET (freshness is the commit; the old build builds the new; no in-program check).

(ns eval-entry
  (:require [clojure.string :as str]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]))

(defn- fail [msg] (binding [*out* *err*] (println (str "eval-entry: " msg))) 1)

(defn- getenv [k] (let [v (System/getenv k)] (when-not (= v "") v)))

(def ^:private env-names
  ;; what the composition reads (the subset of vs.main/env-names lib-chain and the paths below consult)
  ["HOME" "XDG_CACHE_HOME" "VALUESCRIPT_PATH" "VALUESCRIPT_CORE_PATH" "VS_SOURCE_DIR" "VS_CLJ_ROOTS" "VS_CLJS_ROOTS"
   "VS_LIB_ROOTS" "VS_GIT_ROOTS" "VS_HOST_ROOTS" "VS_EVE_ROOT" "VS_EVE_STREAM_USE" "LIB_CHAIN_SKIP" "VS_REPL"])

(defn- memo-read
  "THE HASH MEMO (lane-m/fast-e, 2026-12-01): `<stat-sig> <sha256> <path>` a line, the front's law (front.sources.stat,
   vs.main.fs stat-sig dev:ino:size:mtime-ns) — a path whose signature holds is not read again. MEASURED before: hashing
   the builder (19.6 MB), the core and the rest cost ~0.5 s of this tool's 0.65 s on every new expression."
  [p]
  (reduce (fn [m l] (let [f (str/split l #" " 3)]
                      (if (and (= 3 (count f)) (= 64 (count (nth f 1)))) (assoc m (nth f 2) [(nth f 0) (nth f 1)]) m)))
          {} (str/split-lines (or (and p (fs/read-text p)) ""))))

(defn- manifest
  "`<sha256> <path>` a line for every path (front.sources' form; the kernel's SHA-256, hexed by byte as
   vs.main.build/sha256-hex does), or nil when one cannot be read. With `memo` (a file), a path whose stat signature is
   the memo's takes the memo's sha256, and the memo is rewritten (whole, renamed into place) with every signature read."
  ([ps] (manifest ps nil))
  ([ps memo]
   (let [mm (memo-read memo)
         rows (map (fn [p] (let [sig (fs/stat-sig p) [ms mh] (get mm p)]
                             (if (and sig (= sig ms))
                               [p sig mh]
                               (when-let [b (fs/read-text p)] [p sig (fs/hex (vs.core/rt-crypto-sha256 b) 0 32)]))))
                   ps)]
     (when (every? some? rows)
       (when (and memo (some (fn [[p sig h]] (and sig (not= [sig h] (get mm p)))) rows))
         (let [m2 (reduce (fn [m [p sig h]] (if sig (assoc m p [sig h]) m)) mm rows)
               tmp (str memo "." (System/currentTimeMillis))]
           (when (fs/write-file tmp (apply str (map (fn [[p [sig h]]] (str sig " " h " " p "\n")) m2)))
             (fs/rename tmp memo))))
       (str (str/join "\n" (map (fn [[p _ h]] (str h " " p)) rows)) "\n")))))

(defn- tool-current?
  "1. the tool's own sources against <tooldir>/eval-entry.sources (paths under the tree, as the committed seed's are);
   written when absent"
  [tooldir vsroot]
  (let [fs* ["toolchain/eval-entry.vs" "src/vs/main/read.vs" "src/vs/main/compose.vs" "src/vs/main/fs.vs"]
        m (when-let [ls (manifest (map (fn [f] (str vsroot "/" f)) fs*))]
            (str (str/join "\n" (map (fn [l f] (str (.slice l 0 64) " " f)) (str/split-lines ls) fs*)) "\n"))
        tf (str tooldir "/eval-entry.sources")
        kept (fs/read-text tf)]
    (cond (nil? m) false
          (nil? kept) (fs/write-file tf m)
          :else (= kept m))))

(defn- adopt!
  "2. a sibling entry of <slot> whose sources are `m`: its module and machine code copied into <slot>; true when adopted"
  [slot m]
  (let [up (fs/dirname slot)]
    (boolean
     (some (fn [nm]
             (let [sib (str up "/" nm)]
               (and (not (str/includes? nm ".")) (not= sib slot)
                    (= m (fs/read-text (str sib "/sources")))
                    (fs/copy-file (str sib "/e.wasm") (str slot "/e.wasm"))
                    (fs/copy-file (str sib "/e.cwasm") (str slot "/e.cwasm"))
                    ;; the receipt, in the entry (not on the user's stderr: a miss prints what the leg prints)
                    (fs/write-file (str slot "/adopted") (str nm "\n")))))
           (or (fs/list-names up) [])))))

(defn- entry [tooldir slot form]
  (let [vsroot (or (getenv "VSROOT") "")
        pwd (or (getenv "PWD") "/")
        ;; the leg's -e compiles a copy of the form whose VS_SOURCE_DIR is the form's own scratch directory
        ;; (cli_eval_form, run_program); `compile <slot>/e.vs` reads <slot> the same way
        envm (assoc (reduce (fn [m k] (if-let [v (getenv k)] (assoc m k v) m)) {} env-names) "VS_SOURCE_DIR" slot)
        ctx {:vsroot vsroot :pwd pwd :env envm :memo (atom {})}
        src (str slot "/e.vs")
        rend-path (str vsroot "/scripts/eval-render.vs")
        rend (fs/read-text rend-path)
        ;; ARTIFACT, CORE, CORE_MODULES as vs.main.build names them (artifact, core, core-modules-file)
        art (or (get envm "VALUESCRIPT_PATH") (str vsroot "/src/vs/kernel/wasm/valuescript.wasm"))
        core (or (get envm "VALUESCRIPT_CORE_PATH") (str (fs/dirname art) "/valuescript-core.wasm"))
        mods (str (if (str/ends-with? core ".wasm") (.slice core 0 (- (.-length core) 5)) core) ".modules")]
    (cond
      (= vsroot "") (fail "no VSROOT")
      (not (tool-current? tooldir vsroot)) 75
      (nil? rend) (fail (str "cannot read " rend-path))
      (or (= "1" (get envm "VS_REPL")) (and (not= "0" (get envm "VS_REPL")) (str/includes? form ":vs/repl")))
      (fail "THE REPL MODE could take this form: not kept")
      (not (fs/write-file src (rd/eval-source (str form "\n") rend))) (fail (str "cannot write " src))
      :else
      (let [ps (distinct (filter (fn [p] (and p (fs/file? p)))
                                 (concat [art core mods rend-path (str vsroot "/scripts/vs-wasm-leg") (str vsroot "/bin/vs")]
                                         (c/lib-chain ctx src))))
            m (manifest ps (str (fs/dirname (fs/dirname slot)) "/sha-memo"))]
        (cond
          (nil? m) (fail "cannot read a source")
          (not (fs/write-file (str slot "/sources") m)) (fail (str "cannot write " slot "/sources"))
          :else (do (adopt! slot m) 0))))))

(System/exit
 (let [[tooldir slot form & more] (vec *command-line-args*)]
   (if (or (nil? tooldir) (nil? slot) (nil? form) (seq more))
     (fail "usage: eval-entry <tooldir> <slot> <form>")
     (entry tooldir slot form))))
