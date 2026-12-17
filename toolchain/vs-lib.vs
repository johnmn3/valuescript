(ns vs.tool.vs-lib
  "vs-lib — build and publish a ValueScript library (Release R3; docs/release/LIBRARIES.md). Run with `vs run` from
   the library's own directory (the working directory is the program's `/`; every path below is relative to it):

     vs run <vs>/toolchain/vs-lib.vs new <group/name> <ns>
         scaffold a library in the (empty) working directory: deps.edn (:paths [\"src\"], so a deps.edn git
         coordinate resolves it), bazel.vs.edn (one :library target per namespace with its :caps budget),
         caps.inferred.edn, caps.modules.edn, src/<ns>.vs and .gitignore. Refuses a directory that already has a
         bazel.vs.edn.
     vs run <vs>/toolchain/vs-lib.vs build
         package the compiled modules (`vs compile src/<ns>.vs -o out/vs/<ns>.wasm` first): Layer-1 budgets
         (build-model/check-analysis-budgets!: a library over budget is a compile error), then per target per leg
         prove → drift → Layer-2 budget re-check (build-proof/package-leg!), write caps.proof.edn, write
         bazel.lock.edn's :caps (build-model/lock-with-caps), pack jar/<ns>.jar whose META-INF/vs/caps.edn is the
         lock's proven set (build-jar/pack-jar), and write lib.edn (the coordinate and every digest). Nothing is
         written when a budget is refused.
     vs run <vs>/toolchain/vs-lib.vs check
         THE PUBLISH GATE, before `git push`: the lock verifies (build-model/verify-lock, with each module digest
         read from the jar's own leg), every jar's META-INF/vs/caps.edn is the lock's :caps for its label, every
         jar's sha256 and every source's sha256 is the one lib.edn recorded (a source edited after the build is
         refused: rebuild). Exit 0 PASS · 1 FAIL.

   Provenance: the packaging glue below is toolchain/build-proof.vs package-root's module-leg branch and
   toolchain/build-lock.vs caps!, called in one process (a WASI tool spawns no other tool); the decisions are the
   libraries' (vs.toolchain.build-model, build-proof, build-jar), unchanged. Exit 0 · 1 refused/failed · 2 usage."
  (:require [clojure.string :as str]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.sha256 :as sha]
            [vs.analyzer :as an]))

;; `vs run` preopens the working directory as `/`: the library's root
(def ^:private root "")

(defn- p [rel] (str root "/" rel))

(defn- read-bytes [rel] (let [r (wasi/path-read (p rel))] (if (number? r) nil r)))

(defn- stat-type [rel] (let [r (wasi/path-filestat (p rel))] (if (number? r) nil (.charCodeAt r 16))))

(defn- dir? [rel] (= 3 (stat-type rel)))

(defn- mkdirs! [rel]
  (when (and (> (vs.core/byte-count rel) 0) (not (dir? rel)))
    (let [i (loop [i (dec (vs.core/byte-count rel))] (cond (<= i 0) 0 (= (.charCodeAt rel i) 47) i :else (recur (dec i))))]
      (when (> i 0) (mkdirs! (vs.core/byte-subs rel 0 i)))
      (wasi/path-create-directory (p rel)))))

(defn- parent [rel]
  (let [i (loop [i (dec (vs.core/byte-count rel))] (cond (< i 0) -1 (= (.charCodeAt rel i) 47) i :else (recur (dec i))))]
    (if (> i 0) (vs.core/byte-subs rel 0 i) "")))

(defn- write! [rel s]
  (mkdirs! (parent rel))
  (let [e (wasi/path-write (p rel) s 0)]
    (when-not (= e 0) (throw (ex-info (str "cannot write " rel " (errno " e ")") {:path rel})))))

(defn- need-edn [rel what]
  (let [t (read-bytes rel)]
    (when (nil? t) (throw (ex-info (str "no " what " (" rel ") — run `vs-lib new` first, from the library's directory") {:path rel})))
    (read-string t)))

;; ── names: a namespace's file, target label and module ─────────────────────────────────────────

(defn- ns->path [ns-name] (str/replace (str/replace ns-name "-" "_") "." "/"))

(defn- ns-src [ns-name] (str "src/" (ns->path ns-name) ".vs"))

(defn- ns-label [ns-name] (str "//" (parent (ns-src ns-name)) ":" ns-name))

(defn- ns-module [ns-name] (str "out/vs/" ns-name ".wasm"))

(defn- ns-jar [ns-name] (str "jar/" ns-name ".jar"))

(defn- label-ns [label] (let [i (str/last-index-of label ":")] (subs label (inc i))))

;; The VS leg has two sets, and G4 (docs/release-model-PLAN.md §11.2, release/g4-caps 2026-12-13) keeps them apart.
;; vs-runtime-link: every `vs compile` module links the same runtime and so imports the same preview-1 functions; this is
;; the set build-proof proves a module to (test/fixtures/build/mini caps.proof.edn: mini.core / mini.app / mini.unused all
;; prove these 12). It is the Layer-1 set until a VS analyzer tagger is on integration, so it is the DRIFT ceiling
;; (proven ⊆ inferred) — what the runtime can reach, not what a library is granted.
(def ^:private vs-runtime-link
  #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout"
    "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types"
    "wasi:io/poll" "wasi:io/streams" "wasi:random/random"})

;; A new library's :caps budget is its source's inferred row (U4 §2.10 G4, step 10): the union of every definition's
;; row in the compile's own row inference (vs.analyzer/caps-compile-check's :ns-row), so the scaffold's pure template
;; starts from the empty set. A library that comes to need a capability declares it in its bazel.vs.edn :caps, and D2
;; refuses one whose proven set passes it. (vs-baseline, the fixed eight-name set every library was given, is deleted.)
(defn- inferred-row [src] (set (:caps (:ns-row (an/caps-compile-check src {})))))

;; ── new ──────────────────────────────────────────────────────────────────────────────────────────

(defn- edn-set-lines [s indent]
  (str "#{" (str/join (str "\n" indent "  ") (map pr-str (sort s))) "}"))

(defn- template-src [lib ns-name]   ;; the scaffold's source: one pure definition
  (str "(ns " ns-name "\n  \"" lib ": a ValueScript library.\")\n\n"
       "(defn greeting\n  \"A greeting for `who`.\"\n  [who]\n  (str \"Hello, \" who \"!\"))\n"))

(defn- new! [lib ns-name]
  (when (some? (read-bytes "bazel.vs.edn"))
    (throw (ex-info "bazel.vs.edn already exists here — `vs-lib new` scaffolds an empty directory" {})))
  (when-not (re-matches #"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+" lib)
    (throw (ex-info (str "library name " (pr-str lib) " is not <group>/<name>") {})))
  (when-not (re-matches #"[a-z][a-z0-9_-]*(\.[a-z][a-z0-9_-]*)+" ns-name)
    (throw (ex-info (str "namespace " (pr-str ns-name) " is not a dotted lowercase name (e.g. acme.greet)") {})))
  (let [label (ns-label ns-name)
        src (template-src lib ns-name)]
    (write! "deps.edn"
            (str ";; deps.edn — this library as a deps.edn dependency: a consumer names it by git coordinate\n"
                 ";;   {" lib " {:git/url \"<this repo>\" :git/sha \"<commit>\"}}\n"
                 ";; and the resolver puts :paths on its roots (docs/release/LIBRARIES.md).\n"
                 "{:paths [\"src\"]}\n"))
    (write! "bazel.vs.edn"
            (str ";; bazel.vs.edn — the library's build description (vs-lib new). One :library target per namespace;\n"
                 ";; its :caps is the BUDGET: a library whose capabilities exceed it is refused at build (D2).\n"
                 "{:bazel/version 1\n"
                 " :module {:name " (pr-str lib) " :version \"0.1.0\"}\n"
                 " :paths [\"src\"]\n"
                 " :sisters {:vs {:runtime :wasmtime :version \"45.0.1\"}}\n"
                 " :targets [{:label " (pr-str label) " :sisters [:vs]\n"
                 "            :caps {:vs " (edn-set-lines (inferred-row src) "                       ") "}}]}\n"))
    (write! "caps.inferred.edn"
            (str ";; caps.inferred.edn — Layer-1 inferred sets {label {sister #{…}}}. :vs is the VS runtime's import\n"
                 ";; runtime link set (every `vs compile` module imports it), as test/fixtures/build/mini states it, until a VS\n"
                 ";; analyzer tagger is on integration. build holds the proven set to it (drift: proven ⊆ inferred).\n"
                 (model/render-edn {label {:vs vs-runtime-link}}) "\n"))
    (write! "caps.modules.edn"
            (str ";; caps.modules.edn — the built leg modules {label {sister \"path\"}}: `vs compile` writes them,\n"
                 ";; vs-lib build proves them. out/ is not committed; the jar carries the module.\n"
                 (model/render-edn {label {:vs (ns-module ns-name)}}) "\n"))
    (write! (ns-src ns-name) src)
    (write! ".gitignore" "out/\n")
    ;; `vs compile -o` does not create the output directory (a CLI gap, proposed to R1): make it here
    (mkdirs! "out/vs")
    (println (str "vs-lib: new library " lib " (namespace " ns-name ", target " label ")"))
    (doseq [f ["deps.edn" "bazel.vs.edn" "caps.inferred.edn" "caps.modules.edn" (ns-src ns-name) ".gitignore"]]
      (println (str "  wrote " f)))
    (println (str "next: vs compile " (ns-src ns-name) " -o " (ns-module ns-name) "   then: vs-lib build"))
    0))

;; ── build ────────────────────────────────────────────────────────────────────────────────────────

(defn- package! [config inferred modules]
  ;; toolchain/build-proof.vs package-root, module legs: Layer 1 first, then per leg prove → drift → Layer 2
  (model/check-analysis-budgets! config inferred)
  (doseq [t (:targets config)]
    (when (nil? (get modules (:label t)))
      (throw (ex-info (str "UNMAPPED " (:label t) ": no module in caps.modules.edn") {:label (:label t)}))))
  (reduce
   (fn [m [label leg]]
     (let [rel (get-in modules [label leg])
           _ (when-not (string? rel)
               (throw (ex-info (str label " leg " leg ": vs-lib packages module legs only (a shared-runtime leg is build-proof --package's)") {})))
           bytes (read-bytes rel)
           _ (when (nil? bytes)
               (throw (ex-info (str "no module " rel " for " label " leg " leg " — compile it first: vs compile "
                                    (ns-src (label-ns label)) " -o " rel) {:label label})))
           inf (get-in inferred [label leg])
           _ (when (nil? inf) (throw (ex-info (str "no inferred set for " label " leg " leg " in caps.inferred.edn") {})))
           budget (model/leg-budget config label leg)
           kind (model/target-kind config label)
           r (proof/package-leg! {:label label :leg leg :bytes bytes :inferred inf :budget budget :kind kind})]
       (assoc-in m [label leg]
                 {:proven (set (:proven r)) :inferred (set inf) :headroom (set (:headroom r))
                  :budget (when (some? budget) (set budget)) :kind kind :module rel
                  :digest (sha/hex bytes) :imports (:imports r)})))
   {}
   (for [label (sort (keys modules)) leg (sort-by str (keys (get modules label)))] [label leg])))

(defn- build! []
  (let [config-text (read-bytes "bazel.vs.edn")
        _ (when (nil? config-text) (throw (ex-info "no bazel.vs.edn — run `vs-lib new` first, from the library's directory" {})))
        config (model/read-config config-text)
        inferred (need-edn "caps.inferred.edn" "caps.inferred.edn")
        modules (need-edn "caps.modules.edn" "caps.modules.edn")
        manifest (package! config inferred modules)
        manifest-text (str ";; caps.proof.edn — generated by vs-lib build (the build-proof --package manifest): per target per\n"
                           ";; leg the proven set (what ships), the inferred set it was held to, the budget and the module digest.\n"
                           (model/render-edn manifest) "\n")
        old (read-bytes "bazel.lock.edn")
        _ (when (and (some? old) (not= old (model/lock->text (model/read-lock old))))
            (throw (ex-info "bazel.lock.edn is not the canonical text of its data — the tool never clobbers a lockfile it did not write" {})))
        base (if old (assoc (model/read-lock old) :generated-digest (sha/hex config-text)) (model/skeleton-lock config-text))
        lock (model/lock-with-caps base manifest)
        jars (vec (for [label (sort (keys manifest))]
                    (let [ns-name (label-ns label)
                          legs (into {} (map (fn [[leg row]] [leg (read-bytes (:module row))]) (get manifest label)))
                          bytes (jar/pack-jar lock label ns-name legs)]
                      {:label label :ns ns-name :jar (ns-jar ns-name) :bytes bytes})))
        lib {:name (:name (:module config)) :version (:version (:module config))
             :targets (into {} (map (fn [j] [(:label j) {:ns (:ns j) :jar (:jar j) :jar-sha256 (jar/jar-digest (:bytes j))
                                                          :source (ns-src (:ns j))
                                                          :source-sha256 (let [s (read-bytes (ns-src (:ns j)))] (when s (sha/hex s)))
                                                          :caps (get (:caps lock) (:label j))}])
                                    jars))}]
    ;; every refusal is above: nothing is written unless every leg passed
    (write! "caps.proof.edn" manifest-text)
    (write! "bazel.lock.edn" (model/lock->text lock))
    (doseq [j jars] (write! (:jar j) (:bytes j)))
    (write! "lib.edn" (str ";; lib.edn — written by vs-lib build; vs-lib check verifies it before publishing. Do not edit.\n"
                           (model/render-edn lib) "\n"))
    (println (str "vs-lib: BUILT " (:name lib) " " (:version lib) " · " (count jars) " target(s) · budgets hold · drift holds"))
    (doseq [j jars]
      (println (str "  " (:label j) " -> " (:jar j) " sha256 " (jar/jar-digest (:bytes j)) " (" (vs.core/byte-count (:bytes j)) " bytes)"))
      (println (str "  " (:jar j) "!META-INF/vs/caps.edn:"))
      (println (str "    " (str/trim-newline (get (jar/jar-entries (:bytes j)) "META-INF/vs/caps.edn")))))
    (println "  wrote caps.proof.edn bazel.lock.edn lib.edn")
    0))

;; ── check (the publish gate) ─────────────────────────────────────────────────────────────────────

(defn- check! []
  (let [lib (need-edn "lib.edn" "lib.edn (run vs-lib build)")
        lock-text (read-bytes "bazel.lock.edn")
        manifest-text (read-bytes "caps.proof.edn")
        manifest (when manifest-text (read-string manifest-text))
        lock (when lock-text (model/read-lock lock-text))
        rows (for [[label t] (sort-by key (:targets lib))]
               (let [jb (read-bytes (:jar t))
                     entries (when jb (jar/jar-entries jb))
                     src (read-bytes (:source t))]
                 {:label label :t t :jar jb :entries entries :src src}))
        ;; each manifest module's digest, read from the jar's own leg (out/ is not committed)
        digests (into {} (for [r rows :when (:entries r) [leg row] (get manifest (:label r))]
                           [(:module row) (let [b (get (:entries r) (jar/leg-entry-name leg (:ns (:t r))))] (when b (sha/hex b)))]))
        problems (vec (concat
                       (model/verify-lock {:lock-text lock-text :config-text (read-bytes "bazel.vs.edn") :census-text nil
                                           :manifest-text manifest-text :module-digests digests})
                       (mapcat
                        (fn [r]
                          (let [t (:t r) label (:label r)]
                            (cond
                              (nil? (:jar r)) [(str label ": no jar " (:jar t) " (run vs-lib build)")]
                              :else
                              (concat
                               (when-not (= (jar/jar-digest (:jar r)) (:jar-sha256 t))
                                 [(str (:jar t) " sha256 " (jar/jar-digest (:jar r)) " is not lib.edn's " (:jar-sha256 t))])
                               (let [c (get (:entries r) "META-INF/vs/caps.edn")]
                                 (cond (nil? c) [(str (:jar t) " carries no META-INF/vs/caps.edn")]
                                       (not= (:caps (read-string c)) (get (:caps lock) label))
                                       [(str (:jar t) " META-INF/vs/caps.edn :caps is not bazel.lock.edn's for " label)]
                                       :else nil))
                               (cond (nil? (:src r)) [(str label ": no source " (:source t))]
                                     (not= (sha/hex (:src r)) (:source-sha256 t))
                                     [(str (:source t) " changed since the build (sha256 " (sha/hex (:src r)) ", built from "
                                           (:source-sha256 t) ") — recompile and run vs-lib build")]
                                     :else nil)))))
                        rows)))]
    (if (empty? problems)
      (do (println (str "vs-lib: CHECK PASS " (:name lib) " " (:version lib) " · lock verifies · "
                        (count rows) " jar(s) match lib.edn and the lock's :caps · sources unchanged since the build"))
          (println "publish: commit and push these files (the git repository is the store), then depend on the commit:")
          (println (str "  {" (:name lib) " {:git/url \"<repo url>\" :git/sha \"<commit sha>\"}}"))
          0)
      (do (doseq [x problems] (println (str "vs-lib: CHECK FAIL " x))) 1))))

;; ── main ─────────────────────────────────────────────────────────────────────────────────────────

(defn- usage []
  (println "usage: vs run <vs>/toolchain/vs-lib.vs new <group/name> <ns> | build | check   (from the library's directory)")
  2)

(defn- run [a]
  (cond
    (and (= (count a) 3) (= (get a 0) "new")) (new! (get a 1) (get a 2))
    (and (= (count a) 1) (= (get a 0) "build")) (build!)
    (and (= (count a) 1) (= (get a 0) "check")) (check!)
    :else (usage)))

(System/exit
 (try
   (run (vec *command-line-args*))
   (catch Exception e
     (let [d (ex-data e)]
       (println (str "vs-lib: REFUSED " (ex-message e)
                     (when (:capability d) (str " [capability " (:capability d) "]")))))
     1)))
