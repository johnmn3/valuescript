;; build.vs — the compile (ns vs.main.build), BUILD-CUTOVER §5a group 3: scripts/vs-wasm-leg's compose_argv,
;; compile_here, compile_windowed, form_starts, window_cuts, link_stream, core_variant (and scripts/core-modules, its
;; Python helper), the compile cache, validate_module and the source map's attach, ported.
;;
;; THE ENGINE. Every `wasmtime run <flags> --dir H::G [--env K=V] <module> <args>` the bash makes is here a run of
;; `<aot> --dir H::G [--env K=V] <module> <args>` through the vs.host bridge's proc family — <aot> the native launcher
;; (src/engine/aot/out/vs-aot, VS_AOT overrides), which builds a module's native object once (its cache law:
;; the module's bytes, its names) and runs it. The -W flags drop (the native engine needs none), and so does THE IMAGE
;; (wasmtime's precompiled .cwasm: the native object is the image). A module is built first by `<aot> --build`, its
;; output captured, so a first run's build messages never reach the compile's receipts; a build that fails is named.
;;
;; What stays a host program, each a genuine one: <aot> itself (the engine; `<aot> --build` is also the validation, the
;; counterpart of the bash's `wasmtime compile`), `git` (a git coordinate's clone, git_fetch_root) and `getconf
;; _NPROCESSORS_ONLN` (the windowed compile's default job count, asked only when a compile has more than one window).
;; Everything the bash spawned that is
;; computation is VS here: sha256sum (vs.crypto), cksum (the prelude's key: sha256 here), mktemp / cp / mv / rm / cat /
;; wc (the WASI arms, vs.main.fs), the awk and grep scans, scripts/core-modules.
;;
;; A source THE MACRO ROUTE sends to THE SESSION (it or a library spells a defmacro) compiles in THE SESSION on the
;; native embedder (vs-embed-native, `--exec-load abi`, over the box's `:redef` dev image: compile-session, BUILD-CUTOVER
;; §5 C4); the image is found as the bash finds it, and an absent one is linked here once (vs.main.seslink: the bash's
;; macro_image_link — byform-link's steps — with no bash or Python on the path).
;; A program whose chain reaches the vendored eve links eve compiled from its records (compile-file*); where its records
;; make no stream it is refused, named, exit 70 (it once answered 69, "not served": R1 G15, 2026-11-30). THE LIBRARY STREAM is served and minted here, its bookkeeping
;; vs.toolchain.served's in-process (lib-mint, join: served-stream's verbs, byte-identical to the Python).
;; A user namespace (Clojure's model); text is read by byte through .charCodeAt, .-length and .slice.

(ns vs.main.build
  "The `vs` front's compile, in ValueScript: compose_argv, the windowed compile, the link, the source map, the compile
   cache and validation, run on the native engine through the vs.host bridge (BUILD-CUTOVER §5a group 3)."
  (:require [clojure.string :as str]
            [vs.base.crypto :as crypto]
            [vs.host :as h]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.java :as j]
            [vs.main.read :as rd]
            [vs.main.seslink :as seslink]
            [vs.toolchain.served :as served]
            [vs.toolchain.session :as session]))

;; ── the context and the answers ──────────────────────────────────────────────────────────────────────────────────────

(declare program-def-emit link-core-first? link-builder parse-double* git-fetch-root attach-names vs-tool mesh-link! eve-stream-dir)

(defn env [ctx k] (c/env ctx k))

(defn die
  "bash die: ends the front with `vs: <msg>` on stderr and exit `code` (thrown; vs.main.run's execute catches it)."
  [msg code]
  (throw (ex-info (str "vs: " msg) {:vs.main/exit code})))

(defn out!
  "Writes `s` to the front's stdout, flushed (a child's output follows it) — or, under a compile whose output is
   captured, appends it to the context's :sink-out (an atom)."
  [ctx s]
  (when (and s (not= s ""))
    (if-let [k (:sink-out ctx)] (swap! k str s) (do (print s) (flush)))))

(defn err!
  "Writes `s` to the front's stderr, flushed — or to the context's :sink-err."
  [ctx s]
  (when (and s (not= s ""))
    (if-let [k (:sink-err ctx)] (swap! k str s) (binding [*out* *err*] (print s) (flush)))))

(defn errln! [ctx s] (err! ctx (str s "\n")))

(defn path [ctx p] (fs/absolute (:pwd ctx) p))

(defn artifact
  "ARTIFACT: VALUESCRIPT_PATH, else <vsroot>/src/vs/kernel/wasm/valuescript.wasm."
  [ctx]
  (or (env ctx "VALUESCRIPT_PATH") (str (:vsroot ctx) "/src/vs/kernel/wasm/valuescript.wasm")))

(defn core
  "CORE: VALUESCRIPT_CORE_PATH, else valuescript-core.wasm beside the artifact."
  [ctx]
  (or (env ctx "VALUESCRIPT_CORE_PATH") (str (fs/dirname (artifact ctx)) "/valuescript-core.wasm")))

(defn core-modules-file
  "CORE_MODULES: the module index beside the core."
  [ctx]
  (let [k (core ctx)] (str (if (str/ends-with? k ".wasm") (.slice k 0 (- (.-length k) 5)) k) ".modules")))

;; TMPDIR as an absolute, normalized path. Every scratch directory is made under it, among them the compile's copy of the
;; program (VS_PROGRAM_COPY), which compose maps back to its source by comparing that spelling against the normalized
;; path it reads (compose.vs program-source). macOS sets TMPDIR with a trailing slash (/var/folders/…/T/), so the copy
;; was spelled …/T//vs-compile.…/page.vs, the comparison failed, and a file under VS_CLJS_ROOTS read as a Clojure file
;; under TMPDIR: no CLJS prelude, no dialect. MEASURED before (2026-12-03 04:54-04:55 UTC, 234c7656171, linux-x86_64):
;; `(ns t.a) (defn f [] js/zzzNope)` under VS_CLJS_ROOTS, `vs compile` with TMPDIR=/tmp rc 0, with TMPDIR=/tmp/ rc 75
;; "X 2 0 1601 Unable to resolve symbol: js/zzzNope in this context" — John's Mac, `vs edit --dom` (Veil's page, which
;; no darwin pack has ever carried): "X 2 0 7553 Unable to resolve symbol: js/document in this context".
(defn tmpdir [ctx] (path ctx (or (env ctx "TMPDIR") "/tmp")))

(defn cache-home [ctx] (or (env ctx "XDG_CACHE_HOME") (str (or (env ctx "HOME") "") "/.cache")))

(defn aot
  "The native launcher: VS_AOT, else <vsroot>/src/engine/aot/out/vs-aot."
  [ctx]
  (or (env ctx "VS_AOT") (str (:vsroot ctx) "/src/engine/aot/out/vs-aot")))

(defn memo [ctx k f] (c/memo ctx k f))

;; ── bytes, digests ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn sha256-hex
  "The SHA-256 of a byte string, 64 hex characters — the digest hexed here by byte, not by vs.crypto/sha256-hex.
   MEASURED (2026-11-24 12:10 AM EST, the shipped pair, wasmtime 45.0.1 and the native engine alike): a byte string
   whose first byte is 0x01 is not `string?` (the runtime reads it as a symbol; `(str s)` drops the byte), so
   vs.crypto/sha256-hex refuses every input whose digest begins with 0x01 — one in 256: `(vs.crypto/sha256-hex
   \"178\")` throws `vs.crypto: expected bytes …`, and the front's `vs src` stopped there on src/vs/main/compose.vs
   (sha256 014b9884…). .charCodeAt and .-length read such a string's bytes."
  [bytes]
  (fs/hex (crypto/sha256 bytes) 0 32))

;; THE DIGEST KEPT: a file's SHA-256 outlives the process in <cache>/vs/sha/<the path, escaped> as `<stat-sig> <hex>`,
;; reused while the file's stat signature (dev:ino:size:mtime-ns, fs/stat-sig — the run cache's own rule) is the same.
;; MEASURED before (2026-11-25, 4-core box, CP20 tip, a warm native `vs run` of a 2-form program, ~0.65 s): every run
;; read and hashed the 17.8 MB builder for the symtab's seal (table-ctx) — strace: the whole file read, then ~0.15-0.2 s
;; of hashing, before the run cache's hit.
;; Kept only for an absolute path and a cache home the environment names (XDG_CACHE_HOME or HOME): a front run as a child
;; with the tree preopened as `/` and no HOME (the test runner's bounded compiles) resolved "/.cache" to the TREE and keyed
;; a relative path — MEASURED 2026-11-25 4:12 PM ET, an untracked `.cache/vs/sha/%src%vs%kernel%wasm%valuescript.wasm` in
;; the checkout after a `vs test` run. Otherwise nil: the digest is computed, not kept.
(defn- sha-kept-file [ctx a]
  (let [home (or (env ctx "XDG_CACHE_HOME") (when-let [h (env ctx "HOME")] (when (not= h "") (str h "/.cache"))))]
    (when (and home (str/starts-with? home "/") (str/starts-with? a "/"))
      (str home "/vs/sha/" (str/replace a #"/" "%")))))

(defn file-sha
  "The SHA-256 of the file at `p` (\"absent\" when it cannot be read), kept per context with the file's size and
   mtime (THE DIGEST MEMO's rule: a rewritten file is a new key), and across processes by its stat signature (THE
   DIGEST KEPT)."
  [ctx p]
  (let [a (path ctx p)]
    (memo ctx [:sha a (fs/size a) (fs/mtime a)]
          (fn []
            (let [sig (fs/stat-sig a)
                  kf (sha-kept-file ctx a)
                  kept (when (and sig kf) (fs/read-text kf))
                  i (when kept (.indexOf kept " "))]
              (if (and kept (pos? i) (= sig (.slice kept 0 i)) (= 64 (- (.-length kept) i 1)))
                (.slice kept (inc i) (.-length kept))
                (if-let [b (fs/read-text a)]
                  (let [h (sha256-hex b)]
                    (when (and sig kf (= sig (fs/stat-sig a)))   ; unchanged while it was read: keep it
                      (let [tmp (str kf "." (fs/unique))]
                        (when (and (fs/mkdirs (.slice kf 0 (.lastIndexOf kf "/"))) (fs/write-file tmp (str sig " " h)))
                          (when-not (fs/rename tmp kf) (fs/unlink tmp)))))
                    h)
                  "absent")))))))

(defn sha-line
  "`sha256sum < p` as the bash prints it: the hex, two spaces, `-`, a newline."
  [ctx p]
  (str (file-sha ctx p) "  -\n"))

(defn lines-of [s] (rd/source-lines (or s "")))

(defn- render-lines [xs] (str/join (map (fn [x] (str x "\n")) xs)))

;; ── the native engine ────────────────────────────────────────────────────────────────────────────────────────────────

(defn check-env*
  "check_env: the artifact and the engine must be there (3, 4)."
  [ctx]
  (when-not (fs/file? (path ctx (artifact ctx)))
    (die (str "artifact absent: " (artifact ctx) " (VALUESCRIPT_PATH overrides)") 3))
  (when-not (fs/file? (path ctx (aot ctx)))
    (die (str "the native engine is absent: " (aot ctx) " (VS_AOT overrides; src/engine/aot/build.c builds it)") 4)))

(defn aot-build
  "`<aot> --build m`, its output captured ({:exit :out :err}). Another process building the same module holds vs-aot's
   lock — a directory, `<key>.lock`; the build answers exit 75, `build: being built (lock): <lock>` — so the build is
   asked again once the lock is gone, waiting by the context's :sleep (front.vs hands Thread/sleep in: a vs.* library
   cannot name a Java class's statics, see front.vs) at most 1,200 s in all. MEASURED before (2026-11-23 10:21 PM EST, the
   run A/B beside the compile A/B, the CP18 core's first native build): `vs: the native build of …/valuescript-core.wasm
   failed (… --build, exit 75)` and the run's rc 1."
  [ctx m]
  (loop [waited 0]
    (let [r (h/proc-run [(aot ctx) "--build" m] {:out :capture :err :capture :in :null})
          lock (when (= 75 (:exit r)) (second (re-find #"being built \(lock\): ([^ \n]+)" (str (:err r) (:out r)))))
          nap (:sleep ctx)]
      (if (and lock nap (< waited 1200000))
        (let [w (loop [w 0] (if (and (fs/directory? lock) (< (+ waited w) 1200000)) (do (nap 250) (recur (+ w 250))) w))]
          (recur (+ waited w 250)))
        r))))

(defn native-build!
  "The native object of `module` built (or found) by `<aot> --build`, its messages captured; once per module bytes per
   context. A build that fails ends the front: its output on stderr, exit 1."
  [ctx module]
  (let [m (path ctx module)]
    (memo ctx [:built m (fs/size m) (fs/mtime m)]
          (fn []
            (let [r (aot-build ctx m)]
              (when-not (= 0 (:exit r))
                (err! ctx (:err r))
                (die (str "the native build of " m " failed (" (aot ctx) " --build, exit " (:exit r) ")") 1))
              true)))))

(defn run-module
  "Runs `module` on the native engine: `<aot> <loader opts> <module> <args>`, `opts` the proc-run options (stdin,
   stdout, stderr, cwd). Its map {:exit :out :err :signal}."
  [ctx loader-opts module args opts]
  (native-build! ctx module)
  (h/proc-run (vec (concat [(aot ctx)] loader-opts [module] args)) opts))

(defn interp
  "The interpreter tier: VS_INTERP, else vs-interp beside the native launcher."
  [ctx]
  (or (env ctx "VS_INTERP") (str (fs/dirname (aot ctx)) "/vs-interp")))

(defn run-engine
  "VS_RUN_ENGINE: `interp` (the interpreter tier with promotion) or `native` (the native build, then its run); else
   `dflt`. MEASURED (2026-11-24 1:38–1:53 AM ET, load 1.0–3.3, 12 suite files no engine had built, `vs test` --jobs 1,
   each engine over its own hard-linked copy of the object cache): bash 241.6 s, native 295.7 s, interp with promotion
   294.5 s — a tie, so `vs test` takes the interpreter (BUILD-CUTOVER §5b R3). `vs run` takes it too since vs-interp's
   background build writes its stderr to a log (054892e6e3): MEASURED (2026-11-24 4:18–4:25 AM ET, load 7–13, one
   module a program, each engine its own hard-linked copy of the object cache; seconds, the interpreter's `--ir` and run
   together) — a module's first run, hello 12.58 native / 2.65 interp, nqueen 11 21.22 / 17.74, matmul 200 23.94 /
   30.78 (sum 57.7 / 51.2); a later run, 0.04 / 0.08, 0.28 / 0.46, 13.85 / 15.69 (sum 14.2 / 16.2). The first run of an
   edited program decided it: the native build is paid before the first output, the interpreter starts at once."
  [ctx dflt]
  (let [e (env ctx "VS_RUN_ENGINE")] (if (contains? #{"interp" "native"} e) e dflt)))

(defn program-argv
  "The argv that runs a linked program `module` with the loader options `opts` (`--dir` pairs, `--env`, `--names`) and
   the program's arguments: on the interpreter tier (BUILD-CUTOVER §5b R3) `<vs-interp> --promote N --wasm <module>
   <--dir pairs> <ir> <module> <args>` — the module's IR by `<aot> --ir` (translated once, cached by content), run at once
   interpreted, a function hot past N calls and back-edges (VS_PROMOTE, default 1000) starting the background native
   build that swaps the hot functions in; else, and for options vs-interp does not take (`--env`, `--names`), on the
   native engine, `<aot> <opts> <module> <args>` (vs-aot builds the module's object on its first run).
   WARM IS NATIVE: on the interpreter tier a module whose native object is built already (`<aot> --built`: an earlier
   run's promotion or native run built it; the same cache law, nothing built by the question) runs on the native engine
   from its start. MEASURED before (2026-11-24 10:58–11:00 AM ET, load 2–4, the speed gate's probe over its 1,000,000
   bytes, its object built): the module alone 4.34 s native, 5.70 s wasmtime; `vs run` on the interpreter tier 5.4 s of
   its 10.5 s in vs-interp — the probe's loop is one invocation, promoted only for its next call (no on-stack
   replacement), so every later run ran it interpreted."
  [ctx opts module args dflt]
  (let [dirs-only (loop [o (seq opts)] (cond (nil? o) true (= "--dir" (first o)) (recur (nnext o)) :else false))
        built (and dirs-only (= "interp" (run-engine ctx dflt))
                   (= 0 (:exit (h/proc-run [(aot ctx) "--built" module] {:out :capture :err :capture :in :null}))))
        ir (when (and dirs-only (not built) (= "interp" (run-engine ctx dflt)))
             (let [r (h/proc-run [(aot ctx) "--ir" module] {:out :capture :err :capture :in :null})
                   p (str/trim (or (:out r) ""))]
               (when (and (= 0 (:exit r)) (not= p "")) p)))]
    (if ir
      (vec (concat [(interp ctx) "--promote" (or (env ctx "VS_PROMOTE") "1000") "--wasm" module] opts [ir module] args))
      (vec (concat [(aot ctx)] opts [module] args)))))

(defn guest-env-args
  "guest_env_args: --env pairs of the switches the guest reads with System/getenv, each only when set: VS_UNI_FRAME,
   then THE COMPILER'S SWITCHES (scripts/mesh-fast GUEST_SWITCHES). VS_T1 (jit_wasm.vs w5-f3-read-mask, lever T1) is one:
   MEASURED before (2026-12-03, pair 08eb915035051988) a `VS_T1=1 vs compile` of bench rows wrote a module byte-equal to
   the compile without it — the guest never saw the switch — and VS_T1=1 test runs exercised nothing of T1."
  [ctx]
  (vec (mapcat (fn [n] (when-let [v (env ctx n)] ["--env" (str n "=" v)]))
               ["VS_UNI_FRAME" "VS_ROW_TRACE" "VS_F1" "VS_F3a" "VS_F3b" "VS_F3c" "VS_F3d" "VS_F3e" "VS_F3f" "VS_F3h"
                "VS_F3r" "VS_RUNG" "VS_F2" "VS_F4" "VS_F5" "VS_F5_TRACE" "VS_F5_SPLICE" "VS_TUPLE" "VS_STAB_VEC"
                "VS_LINEVIEW" "VS_F6" "VS_F6_FWD" "VS_F6_LINES" "VS_T1"])))

(def guest-switches
  ["VS_ROW_TRACE" "VS_F1" "VS_F3a" "VS_F3b" "VS_F3c" "VS_F3d" "VS_F3e" "VS_F3f" "VS_F3h" "VS_F3r" "VS_F3j" "VS_RUNG"
   "VS_F2" "VS_F4" "VS_F5" "VS_F5_TRACE" "VS_F5_SPLICE" "VS_TUPLE" "VS_STAB_VEC" "VS_LINEVIEW" "VS_F6" "VS_F6_FWD"
   "VS_F6_LINES" "VS_ROW" "VS_BYTEROW" "VS_T1"])

;; ── the artifact's table, the core ───────────────────────────────────────────────────────────────────────────────────

(defn table-ctx
  "The composition context with the artifact's symbol table: its sealed sidecar <artifact stem>.symtab when the seal
   (its bytes 16..48) is the artifact's sha256 — art_table; nil table otherwise (its fallback, `wasmtime … symtab -`,
   is a process run this front does not make)."
  [ctx]
  (if (:table ctx)
    ctx
    (let [a (artifact ctx)
          sc (str (.slice a 0 (- (.-length a) 5)) ".symtab")
          t (fs/read-text (path ctx sc))
          seal (when (and t (>= (.-length t) 48)) (fs/hex t 16 48))]
      (c/with-table ctx (when (and seal (= seal (file-sha ctx a))) t)))))

(defn core-usable?
  "core_usable: VS_LINK_CORE is not 0, the core is on disk, and its manifest names the artifact's sha256 as its
   builder."
  [ctx]
  (memo ctx [:core-usable]
        (fn []
          (let [k (core ctx) mf (str (.slice k 0 (- (.-length k) 5)) ".manifest.json")]
            (boolean
             (and (not= "0" (env ctx "VS_LINK_CORE")) (fs/file? (path ctx k)) (fs/file? (path ctx (artifact ctx)))
                  (when-let [m (fs/read-text (path ctx mf))]
                    (when-let [want (some (fn [l] (second (re-find #"\"builderSha256\": *\"([0-9a-f]{64})\"" l))) (lines-of m))]
                      (= want (file-sha ctx (artifact ctx)))))))))))

(defn cljs-supported?
  "cljs_supported: does the artifact read THE DIALECT — its table holds vs.analyzer/dialect-directive."
  [ctx]
  (boolean (when-let [t (:table ctx)] (not (neg? (.indexOf t "vs.analyzer/dialect-directive"))))))

;; ── THE ABSENT NAMESPACE (missing_ns) ────────────────────────────────────────────────────────────────────────────────

(defn- makes-ns?
  "does the source `f` make the namespace `ns`: a top-level (ns …) or (in-ns …) form names it"
  [ctx f ns]
  (let [t (or (c/read-source ctx f) "")]
    (and (str/includes? t ns)
         (boolean (some (fn [x] (let [[h n] (when (rd/coll-form? x "(") (nth x 2))]
                                  (and (contains? #{"ns" "in-ns" "clojure.core/in-ns"} h)
                                       (= ns (if (rd/coll-form? n "(") (second (nth n 2)) n)))))
                        (rd/select (rd/read-forms (rd/strip-noise t)) "clj"))))))

(defn missing-ns
  "missing_ns: the first namespace the file or a library it composes requires that nothing serves, as [ns requirer
   basename]; nil when every one is served (a source on the roots, the artifact, the core's members, clojure.test,
   vs.wasm, clojure.core, a guarded probe's caught absence, THE SERVED STREAM, a file read before it that makes the
   namespace: makes-ns?). `ours?`: the libraries (paths) that are not read, vs's own."
  ([ctx file] (missing-ns ctx file (fn [_] false)))
  ([ctx file ours?]
  (let [walk (fn walk [f seen]
               (if-not (= "clj" (c/file-dialect ctx f))
                 [nil seen]
                 (let [g (delay (set (rd/guarded (or (c/read-source ctx f) "") "clj")))]
                   (loop [nss (c/requires-of ctx f) seen seen]
                     (if (empty? nss)
                       [nil seen]
                       (let [ns (first nss)]
                         (if (contains? #{"clojure.test" "vs.wasm" "clojure.core"} ns)
                           (recur (rest nss) seen)
                           (let [p (c/lib-path ctx ns nil f)]
                             (if (nil? p)
                               (cond
                                 (contains? @g ns) (recur (rest nss) seen)
                                 (if (or (= ns "eve") (str/starts-with? ns "eve."))
                                   (and (c/eve-internal-requirer? ctx f) (c/art-has-ns? ctx ns))
                                   (c/art-has-ns? ctx ns)) (recur (rest nss) seen)
                                 (c/core-serves-ns? ctx ns) (recur (rest nss) seen)
                                 (some (fn [x] (makes-ns? ctx x ns)) (cons f seen)) (recur (rest nss) seen)
                                 :else (let [who (if (and (env ctx "VS_PROGRAM_COPY") (= f (env ctx "VS_PROGRAM_COPY")))
                                                   (or (env ctx "VS_PROGRAM_SOURCE") f) f)]
                                         [[ns (fs/basename who)] seen]))
                               (cond
                                 (c/art-has-ns? ctx ns) (recur (rest nss) seen)
                                 (c/eve-stream-has-ns? ctx ns) (recur (rest nss) seen)
                                 (or (contains? seen p) (ours? p)) (recur (rest nss) seen)
                                 :else (let [[m seen] (walk p (conj seen p))]
                                         (if m [m seen] (recur (rest nss) seen)))))))))))))]
    (first (walk file #{})))))

(defn missing-ns-row
  "missing_ns_row: the refusal row on stderr (`X 2 0 0 Could not locate …`) and 75, or nil when nothing is missing."
  ([ctx file] (missing-ns-row ctx file (fn [_] false)))
  ([ctx file ours?]
  (when-let [[ns who] (missing-ns ctx file ours?)]
    (let [rel (c/ns-rel ns)]
      (errln! ctx (str "X 2 0 0 Could not locate " rel ".vs, " rel ".clj, " rel ".cljc or " rel ".cljs on the library roots: no source for namespace " ns " (required by " who ")"))
      75))))

;; ── THE REPL MODE ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn repl-mode?
  "repl_mode: VS_REPL=1 yes, VS_REPL=0 no, else the file's ns form carries ^:vs/repl or {:vs/repl true}."
  [ctx file]
  (case (get (:env ctx) "VS_REPL")
    "1" true
    "0" false
    (boolean (and (c/file? ctx file)
                  (let [s (str/join " " (rd/ns-form-src (or (c/read-source ctx file) "")))]
                    (re-find #"\^:vs/repl([^a-zA-Z0-9*+!?_/-]|$)|:vs/repl[ \t\n\r\f\v,]+true" s))))))

(defn repl-source-args
  "repl_source_args: a REPL-mode program reads files beside its source — VS_SOURCE_DIR at /vs-source, VS_REPL_SOURCE."
  [ctx file]
  (let [d (env ctx "VS_SOURCE_DIR")]
    (if (and (repl-mode? ctx file) d (fs/directory? (path ctx d)))
      ["--dir" (str d "::/vs-source") "--env" "VS_REPL_SOURCE=/vs-source"]
      [])))

(defn program-defs
  "program_defs: THE REPL MODE's map of the program — each top-level def of the files, in order, as `\"<ns>/<name>\"
   \"<kind>\" ` (value for def / defonce / defmulti, fn for defn / defn- and a def of a (fn …)), the namespace the last
   ns / in-ns form before it named (user before any)."
  [ctx files]
  (str/join
   (mapcat
    (fn [f]
      (let [src (or (c/read-source ctx f) "")]
        (loop [ls (lines-of src) d 0 ins false buf [] ns "user" out []]
          (if (empty? ls)
            out
            (let [line (first ls) n (.-length line)
                  [k d ins] (loop [i 0 d d ins ins]
                              (if (>= i n)
                                [n d ins]
                                (let [ch (.charCodeAt line i)]
                                  (cond ins (cond (= ch 92) (recur (+ i 2) d ins) (= ch 34) (recur (inc i) d false) :else (recur (inc i) d ins))
                                        (= ch 59) [i d ins]
                                        (= ch 92) (recur (+ i 2) d ins)
                                        (= ch 34) (recur (inc i) d true)
                                        (or (= ch 40) (= ch 91) (= ch 123)) (recur (inc i) (inc d) ins)
                                        (or (= ch 41) (= ch 93) (= ch 125)) (recur (inc i) (dec d) ins)
                                        :else (recur (inc i) d ins)))))
                  buf (conj buf (.slice line 0 (min k n)) "\n")]
              (if (and (= d 0) (not ins))
                (let [b (str/join buf)
                      [ns out] (if (re-find #"^[ \t\n]*\(" b) (program-def-emit b ns out) [ns out])]
                  (recur (rest ls) d ins [] ns out))
                (recur (rest ls) d ins buf ns out)))))))
    files)))

(defn- program-def-emit
  "program_defs' emit: one top-level form's head and name."
  [b ns out]
  (let [b (str/replace-first b #"^[ \t\n]*\(" "")]
    (if-let [h (re-find #"^[^ \t\n()\[\]{}\"]+" b)]
      (let [rest0 (.slice b (.-length h) (.-length b))
            rest1 (loop [r rest0]
                    (let [r (str/replace-first r #"^[ \t\n]+" "")]
                      (cond (str/starts-with? r "^{") (recur (str/replace-first r #"^\^\{[^}]*\}" ""))
                            (str/starts-with? r "^") (recur (str/replace-first r #"^\^[^ \t\n]+" ""))
                            :else r)))
            rest1 (if (= h "in-ns") (-> rest1 (str/replace-first #"^'" "") (str/replace-first #"^\(quote[ \t\n]+" "")) rest1)]
        (if-let [nm (re-find #"^[^ \t\n()\[\]{}\"^']+" rest1)]
          (cond
            (or (= h "ns") (= h "in-ns")) [nm out]
            (contains? #{"def" "defonce" "defmulti"} h)
            (let [after (str/replace-first (.slice rest1 (.-length nm) (.-length rest1)) #"^[ \t\n]+" "")]
              [ns (conj out (str "\"" ns "/" nm "\" \"" (if (and (= h "def") (re-find #"^\(fn[ \t\n*\[]" after)) "fn" "value") "\" "))])
            (contains? #{"defn" "defn-"} h) [ns (conj out (str "\"" ns "/" nm "\" \"fn\" "))]
            :else [ns out])
          [ns out]))
      [ns out])))

;; ── compose_argv ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- dedupe-into
  "`libs` with each of `more` appended unless it is there already."
  [libs more]
  (reduce (fn [v l] (if (some (fn [x] (= x l)) v) v (conj v l))) libs more))

(defn- served-stream-reached?
  "Does the file's chain compose a source of a vendored family the served stream carries — eve's tree, cohost's or
   cohost's emitted core (eve_stream_decide's test before a mint; docs/cohost-in-vs/PLAN.md K2)."
  [ctx file]
  (let [v (:vsroot ctx)
        fams [(str v "/vendor/eve/") (str v "/vendor/cohost/") (str v "/vendor/cohost-core/")]]
    (boolean (and (not (env ctx "VS_EVE_ROOT"))
                  (some (fn [p] (some (fn [f] (str/starts-with? p f)) fams)) (c/lib-chain ctx file))))))

(defn macro-live?
  "macro_live: does the text hold a `(defmacro` form its read keeps — not in a `;` comment, a string or a regex
   literal, and in no #? / #?@ arm whose feature the file's `dialect` (read_dialect) does not select (:default and :vs
   always, then the dialect's own). Conservative where the read is not followed exactly (a #_ discard, a `(comment …)`,
   an arm a selected earlier arm already decided): such a defmacro counts as kept. The bash's awk reader, line by line
   with the open strings, conditionals and depth carried across lines; here one walk over the bytes, a newline ending a
   comment, a token and a lookahead where the awk's line ends."
  [text dialect]
  (let [n (.-length text)
        at (fn [i] (if (< i n) (.charCodeAt text i) -1))
        delim? (fn [c] (or (= c 32) (= c 9) (= c 10) (= c 44) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125)
                           (= c 34) (= c 59) (= c -1)))
        sel? (fn [ft] (or (= ft "default") (= ft "vs") (= ft dialect)))
        top (fn [fr depth] (let [k (dec (count fr))] (when (and (>= k 0) (= depth (:dep (nth fr k)))) k)))
        done (fn [fr depth]   ; formdone: a form ended at the conditional body level of the innermost frame
               (if-let [k (top fr depth)]
                 (let [f (nth fr k)]
                   (cond (:skip f) (assoc fr k (assoc f :skip false))
                         (not (:exp f)) (assoc fr k (assoc f :exp true))
                         :else fr))
                 fr))
        tok-end (fn [j] (loop [j j] (if (delim? (at j)) j (recur (inc j)))))]
    (loop [i 0 instr false depth 0 fr []]
      (if (>= i n)
        false
        (let [c (.charCodeAt text i)]
          (cond
            instr (cond (= c 92) (recur (+ i 2) true depth fr)
                        (= c 34) (recur (inc i) false depth (done fr depth))
                        :else (recur (inc i) true depth fr))
            (= c 59) (recur (loop [j i] (if (or (>= j n) (= 10 (.charCodeAt text j))) j (recur (inc j)))) false depth fr)
            (or (= c 32) (= c 9) (= c 44) (= c 13) (= c 10)) (recur (inc i) false depth fr)
            (= c 34) (recur (inc i) true depth fr)
            (= c 92) (recur (if (= 10 (at (inc i))) (+ i 2) (tok-end (+ i 2))) false depth (done fr depth))
            (and (= c 35) (= 63 (at (inc i)))
                 (let [j (if (= 64 (at (+ i 2))) (+ i 3) (+ i 2))] (= 40 (at j))))
            (let [j (if (= 64 (at (+ i 2))) (+ i 3) (+ i 2))]
              (recur (inc j) false (inc depth) (conj fr {:dep (inc depth) :exp true :arm "" :skip false})))
            (and (= c 35) (= 34 (at (inc i)))) (recur (+ i 2) true depth fr)
            (and (= c 35) (= 95 (at (inc i))))
            (recur (+ i 2) false depth (if-let [k (top fr depth)] (assoc-in fr [k :skip] true) fr))
            (= c 94) (recur (inc i) false depth (if-let [k (top fr depth)] (if (:exp (nth fr k)) fr (assoc-in fr [k :skip] true)) fr))
            (or (= c 35) (= c 39) (= c 96) (= c 126) (= c 64)) (recur (inc i) false depth fr)
            (or (= c 40) (= c 91) (= c 123))
            (let [fr (if-let [k (top fr depth)] (if (:exp (nth fr k)) (assoc-in fr [k :exp] false) fr) fr)
                  t (at (+ i 9))]
              (if (and (= c 40) (= "defmacro" (.slice text (inc i) (min n (+ i 9))))
                       (or (= t -1) (= t 10) (= t 32) (= t 9) (= t 41))
                       (every? (fn [f] (sel? (:arm f))) fr))
                true
                (recur (inc i) false (inc depth) fr)))
            (or (= c 41) (= c 93) (= c 125))
            (if (top fr depth)
              (recur (inc i) false (dec depth) (done (pop fr) (dec depth)))
              (recur (inc i) false (dec depth) (done fr (dec depth))))
            :else
            (let [j (tok-end i)
                  tok (.slice text i j)]
              (if-let [k (top fr depth)]
                (let [f (nth fr k)]
                  (cond (not (:exp f)) (recur j false depth (done fr depth))
                        (:skip f) (recur j false depth (assoc-in fr [k :skip] false))
                        :else (recur j false depth (assoc fr k (assoc f :arm (if (= 58 (.charCodeAt tok 0)) (.slice tok 1 (.-length tok)) tok)
                                                                    :exp false)))))
                (recur j false depth (done fr depth))))))))))

(defn macro-source?
  "macro_source: does the file or a file of its chain hold a defmacro form its read keeps — a line spelling
   `(defmacro` (at its head, or after anything but a quote) finds the candidate, macro-live? reads it as the compile
   reads it."
  [ctx file]
  (let [has (fn [f] (boolean (and (rd/defmacro-line? (c/own-text ctx f)) (macro-live? (c/read-source ctx f) (c/read-dialect ctx f)))))]
    (boolean (or (has file) (some has (c/lib-chain ctx file))))))

;; THE OVERFLOW MODE IS A WORD OF THE COMPILE'S COMMAND LINE (type-system unit N; docs/type-system/UN-one-number-system.md
;; §2.4a; PLAN §3a, John 2026-12-11: a compile-time flag). `--long-overflow throw` reaches the compile as the context's
;; :long-overflow "throw" (vs.main.run sets it from the parsed verb; absent for the default), and reaches the compiler
;; as the launch word `ovfthrow` of the builder's `compile` and `session` command lines (ovf-words, below: every launch
;; that compiles a program takes it), which boot.vs marks once for the process and the analyzer asks for (ovf-throw?).
;; Not an environment variable (guest-env-args and guest-switches carry no mode) and NEVER the program's text: as first
;; built (N.2 pair 1) the front wrote a form, (--vs-long-overflow "throw"), in front of the composed text and the
;; analyzer obeyed that form wherever it stood, so any source file could compile itself in throw mode — a per-file
;; semantics marker, ruled never to exist. The analyzer now refuses the form, and the front writes none.
;; A default compile's command line, composed text and prelude are byte for byte what they were, and none of its keys
;; gains a mode term. What is keyed by the mode: the compile's flags (compile-file*: compile-cache-key hashes them),
;; THE LIBRARY STREAM (lib-stream-dir) and THE INCREMENTAL RUN's records tree and records (run.vs). The toolchain's own
;; programs are compiled in the default mode whatever the run's (vs-tool-src).
(defn ovf-words
  "THE OVERFLOW MODE's launch words for a builder command line that compiles in the context's mode: [\"ovfthrow\"]
   for throw, [] for the default"
  [ctx]
  (if (= "throw" (:long-overflow ctx)) ["ovfthrow"] []))

(defn- carried-literal
  "the text t as a string literal the reader reads back to t"
  [t]
  (str "\"" (str/replace (str/replace t "\\" "\\\\") "\"" "\\\"") "\""))

(defn carried-resources
  "THE CARRIED RESOURCES: the form that carries into the program each resource its libraries name by literal —
   (io/resource \"<name>\") or (clojure.java.io/resource \"<name>\") in a composed library's source — found as a text
   file of at most 1 MiB under a VS_CLJ_ROOTS root, as `(java.net.URL/-carry! {name text …})`; nil when none is. A run
   preopens only the working directory (the run contract), so the program cannot read a root elsewhere on the host, and a
   JVM reads the same resource out of the dependency's jar (java.net.URL -carried-url answers its jar: URL). MEASURED
   before (2026-12-17, usermanager run 31, natively): selmer.validator's (slurp (io/resource
   \"selmer-error-template.html\")) stopped the load at form 2831, \"Cannot open <nil> as a Reader.\" — the template sits in
   selmer's root under ~/um-deps, outside the run's /."
  [ctx libs]
  (let [roots (vec (for [d (fs/colon-fields (env ctx "VS_CLJ_ROOTS")) :when (not= d "")] (fs/strip-one-slash d)))
        names (when (seq roots)
                (distinct (mapcat (fn [l] (map second (re-seq #"\((?:clojure\.java\.io|io)/resource\s+\"([^\"\\]+)\"" (or (c/own-text ctx l) ""))))
                                  libs)))
        found (keep (fn [n]
                      (some (fn [r]
                              (let [p (str r "/" n) t (when (fs/file? p) (fs/read-text p))]
                                (when (and t (<= (.-length t) 1048576) (not (str/includes? t (str (char 0))))) [n t])))
                            roots))
                    names)]
    (when (seq found)
      (str "(java.net.URL/-carry! {" (str/join " " (map (fn [[n t]] (str (carried-literal n) " " (carried-literal t))) found)) "})\n"))))

(defn compose
  "compose_argv for `compile` over the file (absolute): the libraries compiled in front of it, in order, and the
   prelude written to TMPDIR — {:libs [path…] :pre <pre.vs path or nil> :sources [path…] :dirs [[host guest]…]
   :toks [word…]}, :dirs the preopens after the file's own (the artifact's at /vs1, the prelude's at /vs1-lib, the
   foreign modules' two), :toks the verb's words before the file (link <artifact> [test <prelude>]). :sources is every
   source the prelude composes, in order (`vs compile --print-sources`). `write?` false composes without writing."
  ([ctx file] (compose ctx file true))
  ([ctx file write?]
   (let [t0 ((or (:now ctx) (fn [] 0)))
         tr (fn [what x] (when (env ctx "VS_COMPOSE_TRACE")
                           (errln! ctx (str "COMPOSE-TRACE " what " " (- ((or (:now ctx) (fn [] 0))) t0) " ms")))
              x)
         ctx (tr "table" (table-ctx ctx))
         v (:vsroot ctx)
         art (artifact ctx)
         clj? (= "clj" (c/file-dialect ctx file))
         libs0 (tr "lib-chain" (c/lib-chain ctx file))
         ;; each file's Java libraries, its alias and default libraries, kept in the context's memo (keyed by the
         ;; environment they read): a compile composes up to four times. MEASURED (2026-11-27, a vs.thread program on
         ;; the native front, VS_COMPOSE_TRACE): four composes, three of ~50 s, each spending ~38 s in java-libs over
         ;; the same files
         ;; the key: the variables these answers read (the stream, the Java sources and quoting, the library roots), a
         ;; nil and an absent one alike — not the whole environment (MEASURED: two composes of one compile differ in
         ;; route variables these never read, and the whole-environment key missed)
         ek (mapv (fn [k] (let [x (env ctx k)] (if (= x "") nil x)))
                  ["VS_EVE_STREAM_USE" "VS_EVE_STREAM" "VS_EVE_ROOT" "VS_JAVA_SRC" "VS_JAVA_ROOTS" "VS_JAVA_QUOTED" "VS_LIB_ROOTS"
                   "VS_CLJ_ROOTS" "VS_CLJS_ROOTS" "VS_HOST_ROOTS" "VS_GIT_ROOTS" "VS_SOURCE_DIR" "LIB_CHAIN_SKIP"])
         jl (fn [f] (c/memo ctx [:java-libs f ek] (fn [] (j/java-libs ctx f))))
         ;; a library THE SERVED STREAM carries is not scanned: the stream holds it compiled with the Java its records
         ;; call, and the stream filter below drops it. MEASURED before (2026-12-19, a two-line .vs program requiring one
         ;; .vs library, the served compose of `vs run`): java-libs of the libs 27.6 s, the cohost family's .cljc files
         ;; scanned for Java the stream already links
         served? (if (env ctx "VS_EVE_STREAM_USE") (fn [l] (c/eve-stream-has-file? ctx l)) (fn [_] false))
         ljlibs (reduce (fn [acc lf]
                          (if (or (not= "clj" (c/file-dialect ctx lf)) (str/starts-with? lf (str v "/src/")) (served? lf))
                            acc
                            (dedupe-into acc (remove (fn [l] (= l "NS")) (jl lf)))))
                        [] libs0)
         _ (tr "java-libs of the libs" nil)
         libs (if (seq ljlibs) (into ljlibs (remove (fn [l] (some (fn [x] (= x l)) ljlibs)) libs0)) libs0)
         libs (if clj? (dedupe-into libs (remove (fn [l] (= l "NS")) (jl file))) libs)
         libs (tr "java-libs of the file" (dedupe-into libs (c/memo ctx [:alias-libs file ek] (fn [] (c/alias-libs ctx file)))))
         libs (tr "alias + default" (dedupe-into libs (c/memo ctx [:default-libs file ek] (fn [] (c/default-libs ctx file)))))
         libs (tr "stream filter" (if (env ctx "VS_EVE_STREAM_USE") (vec (remove (fn [l] (c/eve-stream-has-file? ctx l)) libs)) libs))
         data (c/carried-data ctx file)
         carried (mapv (fn [e] (nth e 1)) (c/carried-chain ctx file))
         ;; a host-root source (VS_HOST_ROOTS, or cohost's vendored roots: compose read-dialect) reads as "vs"
         host-dial (and (cljs-supported? ctx)
                        (some (fn [l] (and (c/file? ctx l) (= "vs" (c/read-dialect ctx l)))) (conj libs file)))
         _ (tr "carried" nil)
         clibs (tr "cljs-libs" (j/cljs-libs ctx (into [file] libs)))
         _ (when (and (seq clibs) (not (cljs-supported? ctx)))
             (errln! ctx "vs-wasm-leg: this artifact reads no dialect (vs.analyzer/dialect-directive!): ClojureScript files compile as plain Clojure"))
         dial (or host-dial (and (seq clibs) (cljs-supported? ctx)))
         libs (if (seq clibs) (into clibs (remove (fn [l] (some (fn [x] (= x l)) clibs)) libs)) libs)
         repl? (repl-mode? ctx file)
         ctest (str v "/src/vs/kernel/wasm/vs1_clojure_test.vs")
         names-test (boolean (str/includes? (or (c/own-text ctx file) "") "clojure.test"))
         ;; THE REPL MODE's map of the program reads clojure.test's runtime too when the prelude composes it: `is`
         ;; expands to bare report-pass! / report-fail!, which the REPL reads as user/<name> (stream 8, 2026-11-23)
         [libs rstart] (if repl?
                         (let [;; the namespaces the artifact carries and the libraries THE SERVED STREAM carries are the
                               ;; program's too: the chain above leaves them out, being compiled already. MEASURED before
                               ;; (2026-12-30, src/hosts/cohost-boot's program): its REPL knew cohost.policy and
                               ;; cohost.vs-boot alone, and `(require 'cohost.hosts.vs)` answered "Could not locate
                               ;; vs/reader.vs on the classpath"
                               served (when (env ctx "VS_EVE_STREAM_USE")
                                        (remove (fn [l] (some (fn [x] (= x l)) libs))
                                                (c/lib-chain (assoc-in ctx [:env "VS_EVE_STREAM_USE"] nil) file)))
                               ;; but cohost.core's: its names are the language's, the REPL's vocabulary answers them, and the program
                               ;; carries only the rows it calls. MEASURED before (2026-12-30): listed, `(eval '(bound? v))`
                               ;; and `(eval '(deref a))` answered "nil cannot be called as a function"
                               core (str v "/vendor/cohost-core/src/cohost/core.vs")
                               udefs (program-defs ctx (vec (remove (fn [l] (= l core))
                                                                    (concat (when names-test [ctest]) carried served libs [file]))))
                               embed (str v "/src/vs/repl/embed.vs")
                               ctx2 (if (link-core-first? ctx) ctx (assoc-in ctx [:env "LIB_CHAIN_SKIP"] "vs.http"))
                               libs (dedupe-into libs (conj (c/lib-chain ctx2 embed) embed))
                               nsf (rd/ns-form-src (or (c/read-source ctx file) ""))]
                           [libs (if (seq nsf)
                                   (str "(vs.repl.embed/start! '" (str/join "\n" nsf) " [" udefs "])")
                                   (str "(vs.repl.embed/start! nil [" udefs "])"))])
                         [libs nil])
         ;; THE SHAPES (THE SERVED STREAM, a windowed compile): the stream's rest-def stubs first, so this compile knows
         ;; the served variadic fns' shapes; the join drops their forms
         shp (let [u (env ctx "VS_EVE_STREAM_USE")]
               (when (and u (not (env ctx "VS_EVE_STREAM_SESSION")) (pos? (or (fs/size (str u "/shapes.vs")) 0)))
                 (str u "/shapes.vs")))
         nsuser (and (c/file? ctx file) clj? (or (seq libs) (not= data "") shp) (not (rd/first-form-is-ns? (or (c/read-source ctx file) ""))))
         sources (vec (concat (when names-test [ctest]) libs carried [file]))
         base (tr "sources" {:libs libs :sources sources :dial (boolean dial)})]
     (cond
       (or (seq libs) (not= data "") shp)
       (let [lib0 (concat (when names-test [(or (c/read-source ctx ctest) "")])
                          (mapcat (fn [l] [(if dial (str "#vs/dialect \"" (c/read-dialect ctx l) "\"\n") "")
                                           (or (c/read-source ctx l) "") "\n"])
                                  libs))
             carry (carried-resources ctx libs)
             lpieces (concat (when shp [(or (fs/read-text shp) "")]) (when carry [carry]) lib0)
             pieces (concat lpieces
                            (when (not= data "") [(str data "\n")])
                            (when rstart [(str rstart "\n")])
                            (when nsuser ["(ns user)\n"])
                            (when dial [(str "#vs/dialect \"" (c/read-dialect ctx file) "\"\n")]))
             pre (let [s (str/join pieces)]
                   (str (loop [s s] (if (str/ends-with? s "\n") (recur (.slice s 0 (dec (.-length s)))) s)) "\n"))
             d (str (tmpdir ctx) "/vs1-prelude-" (.slice (sha256-hex pre) 0 16))
             ;; the prelude's line map is written with it, so only a writing compose counts its lines (THE INCREMENTAL
             ;; RUN composes without writing, on every launch: fs/newlines over every library and the stream's shapes)
             pmap (when write? (loop [n 1 out [] ps (concat (when shp [["<eve shapes>" (fs/newlines (or (fs/read-text shp) ""))]])
                                               (when carry [["<carried resources>" (fs/newlines carry)]])
                                               (when names-test [["src/vs/kernel/wasm/vs1_clojure_test.vs" (fs/newlines (or (c/read-source ctx ctest) ""))]])
                                               (map (fn [l] [(if (str/starts-with? l (str v "/")) (.slice l (inc (.-length v)) (.-length l)) l)
                                                             (inc (fs/newlines (or (c/read-source ctx l) "")))])
                                                    libs))]
                    (if (empty? ps)
                      (str/join (if (or (not= data "") rstart nsuser) (conj out (str n "\t<prelude>\n")) out))
                      (let [[label k] (first ps)] (recur (+ n k) (conj out (str n "\t" label "\n")) (rest ps))))))]
         (when write?
           (fs/mkdirs d)
           (when-not (fs/file? (str d "/pre.vs")) (fs/write-file (str d "/pre.vs") pre))
           (when-not (fs/file? (str d "/pre.map")) (fs/write-file (str d "/pre.map") pmap)))
         ;; :lib-bytes — THE LIBRARY PART's byte count (the bash's pre.lib: clojure.test's runtime and the libraries,
         ;; what THE LIBRARY STREAM serves); the program's own tail follows it in the prelude
         ;; :lib-pieces — the prelude when it is libraries and nothing else but carried resources (no clojure.test
         ;; runtime, carried data, REPL start; the served stream's shapes stay in the prelude and out of the pieces: the stream's
         ;; bundle carries the definitions they stub): [[path text] …], each text exactly the prelude's piece for that library
         ;; (its dialect line, its source, a newline), then :tail the prelude's own last words ((ns user), the file's
         ;; dialect line). THE INCREMENTAL RUN (run.vs) keeps each library's definitions as records by these pieces
         (merge base {:pre (str d "/pre.vs") :pre-text pre :lib-bytes (reduce + 0 (map (fn [p] (.-length p)) lpieces))
                      ;; THE CARRIED RESOURCES (carried-resources) are a piece of their own, first, in a namespace of
                      ;; their own: the form defines nothing, so no record holds it, and each library loaded after it
                      ;; reads its resources at load as the whole compile's prelude gives them. MEASURED before
                      ;; (2026-12-19, usermanager on the landed pair 5cbb6b1ce857d283): selmer's template is carried, so
                      ;; the program was refused THE INCREMENTAL RUN and every launch compiled all of its libraries
                      :lib-pieces (when (and (not names-test) (= data "") (not rstart))
                                    (into (if carry [["vs/carried-resources" (str "(ns vs.carried-resources)\n" carry)]] [])
                                          (mapv (fn [l] [l (str (if dial (str "#vs/dialect \"" (c/read-dialect ctx l) "\"\n") "")
                                                                (or (c/read-source ctx l) "") "\n")])
                                                libs)))
                      :dirs (into [[(fs/dirname art) "/vs1"] [d "/vs1-lib"]] (c/foreign-dir-pairs ctx))
                      :toks ["link" (fs/basename art) "test" "pre.vs"]}))
       names-test
       (merge base {:pre (str v "/src/vs/kernel/wasm/vs1_clojure_test.vs") :pre-text nil
                    :dirs (into [[(fs/dirname art) "/vs1"] [(str v "/src/vs/kernel/wasm") "/vs1-lib"]] (c/foreign-dir-pairs ctx))
                    :toks ["link" (fs/basename art) "test" "vs1_clojure_test.vs"]})
       :else
       (merge base {:pre nil :dirs (into [[(fs/dirname art) "/vs1"]] (c/foreign-dir-pairs ctx))
                    :toks ["link" (fs/basename art)]})))))

(defn link-core-first?
  "link_core_first: does the artifact's program link bind a bare core name to the core first — the probe's answer
   cached in TMPDIR by the artifact's sha (vs-wasm-leg-corefirst-<sha16>, the bash's own cache file); absent, the
   probe is not run here and the answer is no (THE REPL MODE then composes no vs.fetch)."
  [ctx]
  (= "1" (str/trim (or (fs/read-text (str (tmpdir ctx) "/vs-wasm-leg-corefirst-" (.slice (file-sha ctx (artifact ctx)) 0 16))) ""))))

(defn builder-argv
  "The builder's invocation on the native engine: guest switches, the file's directory at /, the other preopens, the
   artifact, the verb and its words, the file's basename last."
  [ctx file-dir mode toks dirs base]
  (vec (concat (guest-env-args ctx)
               ["--dir" (str file-dir "::/")]
               (mapcat (fn [[hd g]] ["--dir" (str hd "::" g)]) dirs))))

;; ── form_starts, window_cuts ─────────────────────────────────────────────────────────────────────────────────────────

(def ^:private skip-bytes #{32 9 13 44 35 39 96 126 64 94})
(def ^:private delim-bytes #{32 9 13 44 40 41 91 93 123 125 59 34})

(defn form-starts
  "form_starts: the byte offset (from `base`) of every top-level form of `src`, the reader's boundaries closely
   enough to cut windows at."
  [base src]
  (loop [ls (lines-of src) off base d 0 ins false out []]
    (if (empty? ls)
      out
      (let [line (first ls) n (.-length line)
            [d ins out] (loop [i 0 d d ins ins out out]
                          (if (>= i n)
                            [d ins out]
                            (let [ch (.charCodeAt line i)]
                              (cond
                                ins (cond (= ch 92) (recur (+ i 2) d ins out) (= ch 34) (recur (inc i) d false out) :else (recur (inc i) d ins out))
                                (= ch 59) [d ins out]
                                (= ch 92) (recur (+ i 2) d ins (if (= d 0) (conj out (+ off i)) out))
                                (= ch 34) (recur (inc i) d true (if (= d 0) (conj out (+ off i)) out))
                                (or (= ch 40) (= ch 91) (= ch 123)) (recur (inc i) (inc d) ins (if (= d 0) (conj out (+ off i)) out))
                                (or (= ch 41) (= ch 93) (= ch 125)) (recur (inc i) (dec d) ins out)
                                (and (= d 0) (not (contains? skip-bytes ch)))
                                (let [j (loop [j i] (if (and (< (inc j) n) (not (contains? delim-bytes (.charCodeAt line (inc j))))) (recur (inc j)) j))]
                                  (recur (inc j) d ins (conj out (+ off i))))
                                :else (recur (inc i) d ins out)))))]
        (recur (rest ls) (+ off n 1) d ins out)))))

(defn window-cuts
  "window_cuts: the first form of every window after the first — ceil(total/slice) windows (at least two), each cut
   at the first form starting past its share."
  [total slice starts]
  (let [k (max 2 (quot (+ total slice -1) slice))
        n (count starts)]
    (loop [f 1 i 1 out []]
      (if (or (>= f n) (>= i k))
        out
        (let [s (nth starts f)]
          (if (>= s (/ (* i total) k))
            (recur (inc f) (loop [i i] (if (and (< i k) (>= s (/ (* i total) k))) (recur (inc i)) i)) (conj out f))
            (recur (inc f) i out)))))))

;; ── THE CORE'S MODULES (scripts/core-modules) ────────────────────────────────────────────────────────────────────────

(defn- module-rows
  "The index's rows: [[module funcidx name] …] drop rows and {leaf #{module}} leaf rows."
  [text]
  (reduce (fn [[drops leaves] line]
            (let [p (str/split line #"\t" -1)]
              (cond (and (= "drop" (first p)) (= 4 (count p))) [(conj drops (vec (rest p))) leaves]
                    (and (= "leaf" (first p)) (= 3 (count p))) [drops (update leaves (nth p 2) (fnil conj #{}) (nth p 1))]
                    :else [drops leaves])))
          [[] {}] (lines-of text)))

(defn stream-leaves
  "Every leaf of a record stream's records (tag 1: form, kind, name, the leaves — address, length, bytes —, the
   module's length; tag 2: a closure table; tag 0: a window's end), in order."
  [d]
  (let [n (.-length d)
        u (fn [i] (loop [i i r 0 s 0]
                    (if (>= i n) [r i]
                        (let [b (.charCodeAt d i) r (+ r (bit-shift-left (bit-and b 127) s))]
                          (if (< b 128) [r (inc i)] (recur (inc i) r (+ s 7)))))))]
    (loop [i 0 out []]
      (if (>= i n)
        out
        (let [[t i] (u i)]
          (case t
            0 (recur i out)
            1 (let [[_ i] (u i) [_ i] (u i) [nl i] (u i) i (+ i nl) [k i] (u i)
                    [out i] (loop [m 0 i i out out]
                              (if (>= m k) [out i]
                                  (let [[_ i] (u i) [ln i] (u i)]
                                    (recur (inc m) (+ i ln) (conj out (.slice d i (min n (+ i ln))))))))
                    [_ i] (u i)]
                (recur i out))
            2 (let [[k i] (u i)
                    i (loop [m 0 i i] (if (>= m k) i (let [[cl i] (u i) i (+ i cl) [_ i] (u i) [_ i] (u i)] (recur (inc m) i))))]
                (recur i out))
            out))))))

(defn modules-needed
  "core-modules need: [\"rx+lib\" \"rx:<leaf> lib:<leaf>\"] — the modules the stream's leaves need, in the order rx
   lib (a rx.text leaf needs rx only beside a rx.read one), and the first leaf each was needed for."
  [index-text stream]
  (let [[_ leaves] (module-rows index-text)
        need (reduce (fn [need leaf] (reduce (fn [need m] (if (contains? need m) need (assoc need m leaf))) need (get leaves leaf)))
                     {} (stream-leaves stream))
        need (if (and (not (contains? need "rx")) (contains? need "rx.text") (contains? need "rx.read"))
               (assoc need "rx" (str (get need "rx.text") "+" (get need "rx.read")))
               need)
        ms (filter (fn [m] (contains? need m)) ["rx" "lib"])]
    [(str/join "+" ms) (str/join " " (map (fn [m] (str m ":" (get need m))) ms))]))

(defn module-drops
  "core-modules drops: the drop list (`<funcidx>\\t<name>` lines) of the template carrying the modules `kept`."
  [index-text kept]
  (let [[drops _] (module-rows index-text)
        ks (set kept)]
    (str/join (keep (fn [[m fi nm]] (when-not (contains? ks m) (str fi "\t" nm "\n"))) drops))))

(defn core-variant
  "core_variant: the template carrying `mods` (rx, lib, rx+lib) — the core verb's output over the builder with every
   other module dropped — derived once per builder and module index into <cache>/vs/core-modules/<key>; its path, or
   nil."
  [ctx mods]
  (let [key (.slice (sha256-hex (str (sha-line ctx (artifact ctx)) (sha-line ctx (core-modules-file ctx)))) 0 24)
        dir (str (or (env ctx "VS_CORE_MODULES_CACHE") (str (cache-home ctx) "/vs/core-modules")) "/" key)
        out (str dir "/valuescript-core+" mods ".wasm")
        ;; THE PACK'S (`vs build --seat-pack`), its native build in the pack beside it. MEASURED before (2026-12-27, a first
        ;; launch that compiled a tool of VS's): derived, and built natively from 41,470 to 149,313 ms
        packed (str (:vsroot ctx) "/src/engine/aot/prebuilt/core-modules/" key "/valuescript-core+" mods ".wasm")]
    (cond
      (and (fs/size packed) (pos? (fs/size packed)))
      packed
      (and (fs/size out) (pos? (fs/size out)))
      out
      :else
      (let [_ (fs/mkdirs dir)
            tmp (fs/temp-dir dir ".derive")
            art (artifact ctx)
            drop (module-drops (or (fs/read-text (path ctx (core-modules-file ctx))) "") (str/split mods #"\+"))]
        (when (and tmp (fs/copy-file (path ctx art) (str tmp "/valuescript.wasm"))
                   (fs/copy-file (path ctx (str (.slice art 0 (- (.-length art) 5)) ".names")) (str tmp "/valuescript.names"))
                   (fs/write-file (str tmp "/drop.txt") drop))
          (let [r (run-module ctx ["--dir" (str tmp "::/")] (str tmp "/valuescript.wasm")
                              (concat ["core"] (when (not= drop "") ["drop" "drop.txt"]) ["valuescript.wasm"])
                              {:out :null :err :null :in :null :cwd tmp})]
            (if (and (= 0 (:exit r)) (fs/size (str tmp "/valuescript-core.wasm")))
              (do (fs/rename (str tmp "/valuescript-core.names") (str dir "/valuescript-core+" mods ".names"))
                  (fs/rename (str tmp "/valuescript-core.wasm") out)
                  (fs/rm-rf tmp)
                  out)
              (do (fs/rm-rf tmp) nil))))))))

;; ── the link (link_stream, unres_policy) ─────────────────────────────────────────────────────────────────────────────

(defn unres-policy
  "unres_policy: the link's rows on stderr; under VS_UNRESOLVED=strict a link that names an unresolved callee is
   refused — its rows as `X 5 0 0 … cannot link`, the module removed, 75."
  [ctx err-text rc wasm names]
  (if (and (= rc 0) (= "strict" (env ctx "VS_UNRESOLVED")) (some (fn [l] (str/starts-with? l "unresolved callee ")) (lines-of err-text)))
    (do (err! ctx (render-lines (concat (remove (fn [l] (str/starts-with? l "unresolved callee ")) (lines-of err-text))
                                    (keep (fn [l] (when-let [m (re-matches #"unresolved callee (.*), called in (.*)" l)]
                                                    (str "X 5 0 0 " (nth m 1) ": cannot link: unresolved callee, called in " (nth m 2))))
                                          (lines-of err-text)))))
        (fs/unlink wasm) (fs/unlink names)
        75)
    (do (err! ctx err-text) rc)))

(defn link-stream
  "link_stream: the record stream <lk>/<stem>.rec linked by the template's `pairlink … program` — over the core (or
   the core carrying the modules the stream's leaves need) when it links, again over the builder when the core does
   not carry a name the program names (its U row) — into <lk>/<stem>.wasm; the link's rows on stderr, then
   `LINK-TEMPLATE …`; the link's rc."
  [ctx lk stem]
  (let [fdirs (mapcat (fn [[hd g]] ["--dir" (str hd "::" g)]) (c/foreign-dir-pairs ctx))
        usable (core-usable? ctx)
        [mods need] (if (and usable (fs/file? (path ctx (core-modules-file ctx))))
                      (modules-needed (fs/read-text (path ctx (core-modules-file ctx))) (or (fs/read-text (str lk "/" stem ".rec")) ""))
                      ["" ""])
        tmpl (if (= mods "") (core ctx) (core-variant ctx mods))
        link (fn [t]
               (let [r (run-module ctx (concat ["--dir" (str lk "::/") "--dir" (str (fs/cd-pwd (:pwd ctx) (fs/dirname t)) "::/vs1")] fdirs)
                                   t ["pairlink" (fs/basename t) "program" (str stem ".rec")]
                                   {:out :file :out-file (str lk "/link.out") :err :file :err-file (str lk "/link.err") :in :null})]
                 [(:exit r) (or (fs/read-text (str lk "/link.err")) "")]))]
    (if (and tmpl usable)
      (let [[rc e] (link tmpl)
            u (some (fn [l] (second (re-matches #"U ([^ ]+).*" l))) (lines-of e))]
        (if (or (not= rc 0) (nil? u))
          (let [rc (unres-policy ctx e rc (str lk "/" stem ".wasm") (str lk "/" stem ".names"))]
            (when (= rc 0) (errln! ctx (str "LINK-TEMPLATE " (fs/basename tmpl) (if (= mods "") "" (str " (the " mods " module the core leaves out: " need ")")))))
            (when (= rc 0) (mesh-link! ctx lk stem))
            rc)
          (do (err! ctx (render-lines (filter (fn [l] (str/starts-with? l "U ")) (lines-of e))))
              (fs/unlink (str lk "/" stem ".wasm")) (fs/unlink (str lk "/" stem ".names"))
              (link-builder ctx lk stem link (str " (the core does not carry " u " name(s) this program names: U " u ")")))))
      (link-builder ctx lk stem link (if (not= mods "") (str " (the " mods " module the core leaves out could not be derived)") "")))))

(defn- link-builder [ctx lk stem link why]
  (let [[rc e] (link (artifact ctx))
        rc (unres-policy ctx e rc (str lk "/" stem ".wasm") (str lk "/" stem ".names"))]
    (when (= rc 0) (errln! ctx (str "LINK-TEMPLATE " (fs/basename (artifact ctx)) why)))
    (when (= rc 0) (mesh-link! ctx lk stem))
    rc))

;; ── THE MESH LINK (mesh_link, mesh_link_outputs, mesh_link_map, mesh_move; docs/mesh-in-the-link.md item 11) ────────
;; Under VS_LINK_MESH=1 — the mesh's compile, which takes it by default (cli_mesh: VS_MESH_LINK=0 or
;; VS_MESH_TRANSFORM=1 takes the transform instead) — a successful link is followed by a second link of the same stream,
;; as the worker mesh's module: `pairlink <builder> program mesh <stem>.rec` over the builder, into
;; <lk>/<stem>.threads.wasm (+ .threads.names), its own source map attached, and its sidecar <stem>.threads.wasm.tcb.json
;; written from the link's `MESH` receipt. A builder that writes no receipt leaves no threads module. Never changes rc.

(defn- tail-line [s] (let [ls (lines-of (or s ""))] (if (seq ls) (last ls) "")))
(defn- cut160 [s] (.slice s 0 (min 160 (.-length s))))

(defn mesh-link-outputs
  "mesh_link_outputs: <lk>/<stem>.threads.wasm.tcb.json from the link's `MESH` receipt (transform.py's json.dump keys, in
   its order), when the threads module stands; a module without a receipt, or a receipt lacking a field, is removed
   with its sidecar, said on stderr."
  [ctx lk stem]
  (let [tw (str lk "/" stem ".threads.wasm") tj (str tw ".tcb.json")]
    (if-not (fs/file? tw)
      (fs/unlink tj)
      (let [line (or (some (fn [l] (when (str/starts-with? l "MESH ") l)) (lines-of (fs/read-text (str lk "/link-mesh.err")))) "")
            m (reduce (fn [m w] (let [i (.indexOf w "=")] (if (pos? i) (assoc m (.slice w 0 i) (.slice w (inc i) (.-length w))) m)))
                      {} (remove (fn [w] (= w "")) (str/split (if (str/starts-with? line "MESH ") (.slice line 5 (.-length line)) "") #" ")))
            need ["tcb_base" "tcb_size" "max_data_end" "region_ctr_target" "mem_initial" "mem_maximum" "image_globals" "setters"
                  "queue_capacity" "max_workers" "ks_sync" "snap_globals" "snap_area" "header_size" "region_size"]
            miss (some (fn [k] (when (= "" (get m k "")) k)) need)]
        (if miss
          (do (errln! ctx (str "vs: the mesh link wrote " stem ".threads.wasm without its receipt's " miss ": the thread transform runs instead"))
              (fs/unlink tw) (fs/unlink tj))
          (let [setters (str/join ", " (map (fn [x] (str "\"" x "\"")) (remove (fn [x] (= x "")) (str/split (get m "setters") #","))))]
            (fs/write-file tj (str "{\"tcb_base\": " (get m "tcb_base") ", \"tcb_size\": " (get m "tcb_size")
                                   ", \"max_data_end\": " (get m "max_data_end") ", \"region_ctr_target\": " (get m "region_ctr_target")
                                   ", \"mem_initial\": " (get m "mem_initial") ", \"mem_maximum\": " (get m "mem_maximum")
                                   ", \"image_globals\": " (get m "image_globals") ", \"setters\": [" setters "]"
                                   ", \"queue_capacity\": " (get m "queue_capacity") ", \"max_workers\": " (get m "max_workers")
                                   ", \"ks_sync\": " (if (= "1" (get m "ks_sync")) "true" "false")
                                   (if (= "-" (get m "snap_globals"))
                                     ", \"snap\": null"
                                     (str ", \"snap\": {\"globals\": " (get m "snap_globals") ", \"area\": " (get m "snap_area")
                                          ", \"exports\": [\"vs_boot\", \"vs_run\", \"vs_restore\"]}"))
                                   ", \"header_size\": " (get m "header_size") ", \"region_size\": " (get m "region_size") "}"))))))))

(defn mesh-link-map
  "mesh_link_map: the threads module's own source map — the attach tool over <stem>.threads.wasm, its names and the
   same windows (run once, no --wait), so a meshed trap's frames are read through the module that ran. Under
   :map-records (THE INCREMENTAL RUN: its records tree, its source in :map-vsroot) the definitions the run reused, which
   no window holds, map through their records (by hand 2026-12-08: deep.vs's `r` read `-`, then deep.vs:2:13). A map
   the tool cannot attach leaves the module as linked, said on stderr."
  [ctx lk stem]
  (when (and (not= "0" (env ctx "VS_SOURCEMAP")) (fs/directory? (str lk "/r0")) (fs/file? (str lk "/" stem ".threads.names")))
    (let [sm (str lk "/" stem ".threads.sm.wasm")
          base (:form-base ctx)
          args (vec (concat [(str lk "/" stem ".threads.wasm") (str lk "/" stem ".threads.names")
                             (or (env ctx "VS_SOURCEMAP_SOURCE") (str stem ".vs")) "-o" sm]
                            (when-let [r (:map-records ctx)] ["--records" r "--vsroot" (:map-vsroot ctx)])
                            (when base ["--form-base" (:forms base)])
                            (loop [i (if base (:runs base) 0) out []] (if (fs/directory? (str lk "/r" i)) (recur (inc i) (conj out (str lk "/r" i))) out))))
          tool (vs-tool ctx "attach-sourcemap")]
      (when tool
        (let [r (run-module ctx ["--dir" "/::/"] tool args {:in :null :out :capture :err :capture})]
          (if (and (= 0 (:exit r)) (fs/size sm) (pos? (fs/size sm)))
            (fs/rename sm (str lk "/" stem ".threads.wasm"))
            (do (fs/unlink sm)
                (errln! ctx (str "vs: the mesh link's source map was not attached: " (cut160 (tail-line (str (:out r) (:err r)))))))))))))

(declare read-trim)

(defn- stream-whole "the whole stream that the one in d was selected from (served.vs `mods`), or d itself" [d]
  (let [w (first (lines-of (fs/read-text (str d "/mods"))))] (if (or (nil? w) (= w ".") (= w "")) d w)))

(defn mesh-link!
  "mesh_link: under VS_LINK_MESH=1 the stream <lk>/<stem>.rec linked again as the worker mesh's module over the builder
   (`pairlink <builder> program mesh`), the plain module and its names kept aside and put back; the link's `MESH` lines
   on stderr, then the sidecar (mesh-link-outputs). Under :mesh-only (THE INCREMENTAL RUN, where only the threads module
   runs) there is no plain module: this is the stream's one link.
   Under VS_LINK_CORE=1 (`vs build --run-core`) the module is THE READY-MADE CORE (run-core): `pairlink <builder> mesh
   host`, the members left to ask for a definition that comes later, and the stream's run list stands beside it as
   <stem>.threads.run"
  [ctx lk stem]
  (when (= "1" (env ctx "VS_LINK_MESH"))
    (let [p (fn [s] (str lk "/" stem s))
          plain (str lk "/.plain/" stem)
          core? (= "1" (env ctx "VS_LINK_CORE"))
          only (or (:mesh-only ctx) (and core? (not (fs/file? (p ".wasm")))))]
      (doseq [s [".threads.wasm" ".threads.names" ".threads.wasm.tcb.json"]] (fs/unlink (p s)))
      (fs/mkdirs (str lk "/.plain"))
      (when (or only (fs/rename (p ".wasm") (str plain ".wasm")))
        (when (and (not only) (fs/file? (p ".names"))) (fs/rename (p ".names") (str plain ".names")))
        (let [art (artifact ctx)
              fdirs (mapcat (fn [[hd g]] ["--dir" (str hd "::" g)]) (c/foreign-dir-pairs ctx))
              r (run-module ctx (concat ["--dir" (str lk "::/") "--dir" (str (fs/cd-pwd (:pwd ctx) (fs/dirname art)) "::/vs1")] fdirs)
                            art (vec (concat ["pairlink" (fs/basename art)] (if core? ["mesh" "host"] ["program" "mesh"])
                                             ;; the served stream's forms run into THE BOOT SNAPSHOT (boot.vs `boot <n>`)
                                             (when-let [n (when-let [d (when-not core? (env ctx "VS_EVE_STREAM_USE"))] (read-trim (str d "/forms")))]
                                               (when (re-matches #"[0-9]+" n) ["boot" n]))
                                             [(str stem ".rec")]))
                            {:out :file :out-file (str lk "/link-mesh.out") :err :file :err-file (str lk "/link-mesh.err") :in :null})
              e (or (fs/read-text (str lk "/link-mesh.err")) "")
              rc (:exit r)]
          (if (and (= rc 0) (fs/size (p ".wasm")) (pos? (fs/size (p ".wasm"))) (some (fn [l] (str/starts-with? l "MESH ")) (lines-of e)))
            (do (fs/rename (p ".wasm") (p ".threads.wasm"))
                (when (fs/file? (p ".names")) (fs/rename (p ".names") (p ".threads.names")))
                ;; and THE WHOLE STREAM its own was selected from, which `vs build --run-core` ships beside it
                (when core? (let [d (env ctx "VS_EVE_STREAM_USE")]
                              (fs/copy-file (str d "/run") (p ".threads.run"))
                              (fs/write-file (p ".threads.stream") (str (stream-whole d) "\n"))
                              (fs/copy-file (str (eve-stream-dir ctx) ".scans") (p ".threads.scans"))))
                (when-not (or only core?) (mesh-link-map ctx lk stem)))   ; :mesh-only: the map waits for a trap (run.vs run-incremental)
            (do (fs/unlink (p ".wasm")) (fs/unlink (p ".names"))
                (when-not (= rc 0)
                  (errln! ctx (str "vs: the mesh link stopped (rc " rc ": " (cut160 (tail-line e)) "): the thread transform runs instead")))))
          (when-not only
            (fs/rename (str plain ".wasm") (p ".wasm"))
            (when (fs/file? (str plain ".names")) (fs/rename (str plain ".names") (p ".names"))))
          (fs/rm-rf (str lk "/.plain"))
          (err! ctx (render-lines (filter (fn [l] (str/starts-with? l "MESH")) (lines-of e))))
          (mesh-link-outputs ctx lk stem))))))

(defn mesh-move
  "mesh_move: the mesh link's outputs travel with the module they were linked beside — <from>'s <stem>.threads.wasm and
   its .tcb.json (and .threads.names) to <to>'s, both or neither; a stale pair beside <to> is removed."
  [from to]
  (let [tw (fn [m] (str (.slice m 0 (- (.-length m) 5)) ".threads.wasm"))
        f (tw from) t (tw to)
        beside (fn [m x] (str (.slice m 0 (- (.-length m) 5)) x))
        fnm (beside f ".names") tnm (beside t ".names")]
    (if (and (fs/file? f) (fs/file? (str f ".tcb.json")))
      (when-not (= f t)
        (when (fs/move-file f t) (fs/move-file (str f ".tcb.json") (str t ".tcb.json")))
        (if (fs/file? fnm) (fs/move-file fnm tnm) (fs/unlink tnm))
        (doseq [x [".run" ".stream" ".scans"]] (when (fs/file? (beside f x)) (fs/move-file (beside f x) (beside t x)))))   ; VS_LINK_CORE=1
      (do (fs/unlink t) (fs/unlink (str t ".tcb.json")) (fs/unlink tnm)))))

;; ── the toolchain's programs (vs_tool) and the source map (attach_begin / attach_end) ────────────────────────────────

(declare compile-file compile-file*)

(defn launcher-id
  "This front's identity in a cache key: the SHA-256 of its own sources (src/vs/main.vs and src/vs/main/*.vs) — the
   bash keys on its own bytes ($0)."
  [ctx]
  (memo ctx [:launcher-id]
        (fn []
          (let [d (str (:vsroot ctx) "/src/vs/main")
                names (sort (filter (fn [nm] (str/ends-with? nm ".vs")) (or (fs/list-names (path ctx d)) [])))
                files (cons (str (:vsroot ctx) "/src/vs/main.vs") (map (fn [nm] (str d "/" nm)) names))]
            (sha256-hex (str/join (map (fn [p] (sha-line ctx p)) files)))))))

(defn vs-tool-src
  "vs_tool over the program at `src` (a toolchain program, or another the toolchain compiles as one: the kernel's
   wat-port.vs), compiled once into <cache>/vs-tools/<name>-<key>.wasm; its path, or nil (vs-tool)."
  [ctx0 name src]
  (if-not (c/file? ctx0 src)
    (do (errln! ctx0 (str "vs: the tool " src " is absent")) nil)
    (let [;; A TOOL IS THE LANGUAGE'S PROGRAM: it compiles on the language's core (VS_CORE=vs), whatever core the program
          ;; it serves runs on. MEASURED before (K6, 2026-12-09 ~4:35 PM ET, VS_CORE unset): the default core's
          ;; attach-sourcemap was 26 MB against the language core's 4.4 MB, cost a 5-minute native build (4,473 C files)
          ;; before its first run, and on a five-line program's link tripped `RUN-TRIP form 6109 … Wrong number of args
          ;; (1) passed to a fn` after `go`, so every `vs run` on the default core failed "the source map was not
          ;; attached"; the language core's build of the same source attached that link's map (7 functions, 67 mappings)
          ctx (c/with-env ctx0 "VS_CORE" "vs")
          cache (str (cache-home ctx) "/vs-tools")
          ;; THE SURFACE THE FRONT COMPILED IT ON joins the key: the default core's refer (compose.vs, read.vs) and
          ;; VS_CORE. MEASURED (2026-12-05 ET, the merged maintenance + cohost tree): an attach-sourcemap built by the
          ;; cohost front (cohost.core referred into every program) was served to the maintenance front's build under
          ;; the same key, and the source map's attach tripped on cohost.core/str.
          d (str (:vsroot ctx) "/src/vs/main")
          files (concat [src (artifact ctx) (core ctx) (str d "/compose.vs") (str d "/read.vs")] (c/lib-chain ctx src))
          key (.slice (sha256-hex (str "vs-main-tool-key-v2 " name " core=" (or (env ctx "VS_CORE") "") "\n"
                                       (str/join (map (fn [f] (str (file-sha ctx f) "\n")) files)))) 0 16)
          out (str cache "/" name "-" key ".wasm")
          ;; THE PACK'S TOOL: the engine pack carries the tools it built under the same key in
          ;; src/engine/aot/prebuilt/vs-tools (build-and-pack.sh harvest_dir vs-tools, with their AOT objects). Before a
          ;; compile, that module and its names are copied into the cache. MEASURED before (John's Mac, 0f57675ede0, the
          ;; first bin/vs bench): "vs-aot: building module scoreboard-0001a028df2e3eff.building.wasm … 167 to compile", 49 s
          pre (str (:vsroot ctx) "/src/engine/aot/prebuilt/vs-tools/" name "-" key)]
      (when (and (not (and (fs/size out) (pos? (fs/size out))))
                 (fs/size (str pre ".wasm")) (pos? (fs/size (str pre ".wasm"))) (fs/file? (str pre ".names")))
        (fs/mkdirs cache)
        (let [tw (str cache "/" name "-" key ".seed.wasm") tn (str cache "/" name "-" key ".names")]
          (when (and (fs/copy-file (str pre ".names") tn) (fs/copy-file (str pre ".wasm") tw))
            (fs/rename tw out))))
      (if (and (fs/size out) (pos? (fs/size out)))
        out
        (do (fs/mkdirs cache)
            (let [tmp (str cache "/" name "-" key ".building.wasm")
                  ;; a tool is the toolchain's, compiled in the default overflow mode whatever the run's (ovf-words)
                  r (compile-file (assoc-in (dissoc ctx :long-overflow) [:env "VS_SOURCEMAP"] "0") src {:out tmp :quiet true})]
              ;; the names move with the module: vs-aot keys a module with <stem>.names beside it on both (its cache law,
              ;; "names:<sha256>"), so the compile's validation built the named key, and a tool left without its names
              ;; was built a second time, whole, unnamed, at its first run. MEASURED (2026-11-24, 12:47 PM–1:05 PM ET, the native
              ;; session-image link, load 11–20): wat-port.wasm, kernel-assemble.wasm and bake.wasm each built twice
              (if (and (= 0 (:exit r)) (fs/file? tmp))
                (let [tn (str (.slice tmp 0 (- (.-length tmp) 5)) ".names")]
                  (fs/rename tmp out)
                  (when-not (and (fs/file? tn) (fs/rename tn (str (.slice out 0 (- (.-length out) 5)) ".names"))) (fs/unlink tn))
                  out)
                (do (err! ctx (:log r)) (errln! ctx (str "vs: the tool " src " did not compile")) nil))))))))

(defn vs-tool
  "vs_tool: the toolchain program toolchain/<name>.vs compiled once into <cache>/vs-tools (the key: the program, its
   chain, the builder, the core — each by its SHA-256; not this front, as stream 5's 77dc9780e7 (D13) stopped keying
   the tool on the launcher's bytes), its own compile attaching no source map; its path.
   A tool that does not compile: its compile output on stderr, nil."
  [ctx name]
  (vs-tool-src ctx name (str (:vsroot ctx) "/toolchain/" name ".vs")))

(defn warm-natives!
  "THE NATIVE WARM-UP: the native objects a compile can need built ahead — the builder's, the core's, and each core
   variant's (rx, lib, rx+lib: derived, then built) — so a caller that bounds its compiles (vs test's per-file bound)
   does not pay them inside a bound — and the source map's tool (toolchain/attach-sourcemap.vs, compiled once by
   vs-tool, then built), which every compile's link runs unless VS_SOURCEMAP=0. Each step is a cache hit once done
   (vs-aot's cache law; core-variant's file; vs-tool's), so a warm box pays only the lookups. Answers the count of
   objects checked.
   MEASURED before (2026-11-25, frodo #19, a fresh clone and caches, the native suite A/B's 17 DIFFs): 6 files walled
   at their 60 s compile bound on the first native compiles — the front's object was built by its warm-up, the
   builder's and the core variants' inside the files' bounds; the same files with the caches warm all passed. MEASURED
   (2026-11-26 5:27-5:38 AM ET, this box, fresh caches, a one-deftest file needing the lib variant) with the builder,
   core and variants warmed: still WALLED(compile rc 124: timeout 60s) on every run — the windowed compile 30 s, then
   the attach-sourcemap tool's first native build, killed at the bound each time, so never kept."
  [ctx]
  (native-build! ctx (artifact ctx))
  (+ (if (= "0" (env ctx "VS_SOURCEMAP")) 0 (if-let [t (vs-tool ctx "attach-sourcemap")] (do (native-build! ctx t) 1) 0))
     (if (and (core-usable? ctx) (fs/file? (path ctx (core-modules-file ctx))))
       (do (native-build! ctx (core ctx))
           (+ 2 (count (keep (fn [mods] (when-let [v (core-variant ctx mods)] (native-build! ctx v)))
                             ["rx" "lib" "rx+lib"]))))
       1)))

(defn- hydrate-sourcemap!
  "VS_SOURCEMAP_HYDRATE=1: the functions the map's first pass left without a source, in the windows its --unmapped
   wrote (<lk>/hyd/w<i>.wasm, a module of a window's functions; w<i>.fns their positions), read back as wasm DSL:
   `wasm2wat --enable-all --no-check --generate-names --fold-exprs` (wabt, on PATH) of each, then
   toolchain/detranspile-wasm.vs `hydrate` of all its functions to h<i>.vs and h<i>.idx (an empty pair where a window
   did not read), VS_COMPILE_JOBS windows at a time (default: the processors). The directory, or nil (the reason on
   stderr) when nothing was read."
  [ctx lk]
  (let [d (str lk "/hyd")
        n (loop [i 0] (if (fs/file? (str d "/w" i ".wasm")) (recur (inc i)) i))
        tool (when (pos? n) (vs-tool ctx "detranspile-wasm"))
        njobs (let [v (env ctx "VS_COMPILE_JOBS")]
                (if (and v (re-matches #"[0-9]+" v) (pos? (parse-long v)))
                  (parse-long v)
                  (let [r (h/proc-run ["getconf" "_NPROCESSORS_ONLN"] {:out :capture :err :null :in :null})
                        k (when (= 0 (:exit r)) (parse-long (str/trim (or (:out r) ""))))]
                    (if (and k (pos? k)) k 2))))
        w (fn [i] (str d "/w" i))
        ;; each window's WAT (wabt: a tenth of a second a window), then its reading
        wat? (fn [i]
               (let [k (count (filter (fn [l] (not= l "")) (lines-of (or (fs/read-text (str (w i) ".fns")) ""))))
                     r (h/proc-run ["wasm2wat" "--enable-all" "--no-check" "--generate-names" "--fold-exprs" (str (w i) ".wasm") "-o" (str (w i) ".wat")]
                                   {:out :capture :err :capture :in :null})]
                 (fs/write-file (str (w i) ".l") (apply str (map (fn [j] (str j "\n")) (range k))))
                 (or (= 0 (:exit r))
                     (do (errln! ctx (str "vs: compile: hydrated window " i ": wasm2wat (wabt, on PATH): " (cut160 (tail-line (str (:out r) (:err r))))))
                         (fs/write-file (str d "/h" i ".vs") "") (fs/write-file (str d "/h" i ".idx") "")
                         false))))
        start (fn [i] (h/proc-spawn [(aot ctx) "--dir" "/::/" tool "hydrate" (str (w i) ".wat") (str (w i) ".l") (str d "/h" i ".vs") (str d "/h" i ".idx")]
                                    {:out :file :out-file (str (w i) ".log") :err :file :err-file (str (w i) ".err") :in :null}))
        done! (fn [i rc]
                (let [ok (and (= rc 0) (fs/file? (str d "/h" i ".vs")) (fs/file? (str d "/h" i ".idx")))]
                  (when-not ok
                    (errln! ctx (str "vs: compile: hydrated window " i " not read: " (cut160 (tail-line (str (fs/read-text (str (w i) ".log")) (fs/read-text (str (w i) ".err")))))))
                    (fs/write-file (str d "/h" i ".vs") "") (fs/write-file (str d "/h" i ".idx") ""))
                  (fs/unlink (str (w i) ".wat"))
                  ok))]
    (when tool
      (native-build! ctx tool)
      (loop [todo (filterv wat? (range n)) running {} any? false]
        (cond
          (and (seq todo) (< (count running) njobs))
          (recur (rest todo) (assoc running (start (first todo)) (first todo)) any?)
          (seq running)
          (let [r (h/proc-wait nil) i (get running (:id r))]   ; nil: another's child (a seat's native build, seat.vs)
            (recur todo (dissoc running (:id r)) (or (and i (done! i (:exit r))) any?)))
          any? d
          :else (do (errln! ctx "vs: compile: no hydrated window read") nil))))))

(defn attach-sourcemap
  "attach_begin + attach_end, in sequence: the source map's tool over the windows <lk>/r<i>/ and the linked
   <lk>/<stem>.wasm, `go` on its stdin; its module takes the link's place. VS_SOURCEMAP=0 attaches nothing. `ls`, a
   served LIBRARY STREAM's {:runs R :forms F} (R a number, F its text) or nil: the walk starts at r<R>, `--form-base F`.
   The template's functions and the served stream's are mapped from the records tree they were linked from
   (<vsroot>/records, --records: with VS_SOURCEMAP_EMBED=1, or VS_SOURCEMAP_RECORDS=1; VS_SOURCEMAP_RECORDS=0 never);
   VS_SOURCEMAP_EMBED=1 embeds every source's
   text (--embed: a page build's map, which DevTools reads with nothing served beside it); VS_SOURCEMAP_HYDRATE=1 gives
   the functions no source covers the program's own reading as wasm DSL (hydrate-sourcemap!, a second pass of the tool
   with --hydrated). true, or false with the reason on stderr."
  [ctx lk stem file pre ls]
  (if (= "0" (env ctx "VS_SOURCEMAP"))
    true
    (let [tool (vs-tool ctx "attach-sourcemap")
          pm (when pre (str (.slice pre 0 (- (.-length pre) 3)) ".map"))
          rr (str (:vsroot ctx) "/records")
          hyd? (= "1" (env ctx "VS_SOURCEMAP_HYDRATE"))
          ;; the records pass costs a page build ~20 s (MEASURED 2026-12-05, aegis's client, 43,226 functions: 20.5 s of
          ;; the tool's 59 s, its first pass) — on with --embed (a page build), else only when asked
          rec? (case (env ctx "VS_SOURCEMAP_RECORDS") "1" true "0" false (= "1" (env ctx "VS_SOURCEMAP_EMBED")))
          args (vec (concat [(str lk "/" stem ".wasm") (str lk "/" stem ".names") (or (env ctx "VS_SOURCEMAP_SOURCE") (fs/basename file))
                             "-o" (str lk "/" stem ".sm.wasm") "--wait"]
                            (when-let [f (env ctx "VS_SOURCEMAP_FILE")] ["--file" f])
                            (when-let [f (env ctx "VS_SOURCEMAP_CONTENT")] ["--content" f])
                            (when (and pm (fs/file? pm)) ["--prelude-map" pm])
                            (when (and rec? (fs/directory? rr)) ["--records" rr "--vsroot" (:vsroot ctx)])
                            (when (= "1" (env ctx "VS_SOURCEMAP_EMBED")) ["--embed"])
                            ;; THE LIBRARY STREAM: its runs are mapped by the compile that minted them, not walked again —
                            ;; the tool reads the program's runs, numbered after the stream's forms (attach_begin's rule)
                            (when ls ["--form-base" (:forms ls)])
                            (loop [i (if ls (:runs ls) 0) out []] (if (fs/directory? (str lk "/r" i)) (recur (inc i) (conj out (str lk "/r" i))) out))))
          run (fn [extra] (when tool (run-module ctx ["--dir" "/::/"] tool (vec (concat args extra))
                                                 {:in :text :in-text "go\n" :out :capture :err :capture})))
          ok? (fn [r] (and r (= 0 (:exit r)) (fs/size (str lk "/" stem ".sm.wasm")) (pos? (fs/size (str lk "/" stem ".sm.wasm")))))
          r (run (when hyd? (concat ["--unmapped" (str lk "/hyd")]
                                    (when-let [w (env ctx "VS_SOURCEMAP_HYDRATE_WINDOW")] (when (re-matches #"[0-9]+" w) ["--hydrate-window" w])))))
          r (if (and hyd? (ok? r))
              (if-let [d (hydrate-sourcemap! ctx lk)]
                (do (fs/unlink (str lk "/" stem ".sm.wasm")) (run ["--hydrated" d]))
                r)
              r)]
      (if (ok? r)
        (do (fs/rename (str lk "/" stem ".sm.wasm") (str lk "/" stem ".wasm")) true)
        (do (fs/unlink (str lk "/" stem ".sm.wasm"))
            (errln! ctx (str "vs: compile: the source map was not attached: " (str/trimr (str (:out r) (:err r)))))
            false)))))

;; ── THE LIBRARY STREAM (lib_stream_bytes, lib_stream_dir, lib_stream_ready, lib_stream_mint) ─────────────────────────
;; A composed prelude's library part (clojure.test's runtime and the libraries: compose's :lib-bytes) is compiled once
;; and kept as <cache>/vs-hosts/lib-stream/<key>/{r<j>/, p.rec, runs, forms, namespaces, shapes.vs, shapes.forms,
;; macros}; a later compile whose library part is the same bytes composes only the shapes and its own tail and links
;; the stream's runs first. The stream's bookkeeping is vs.toolchain.served's (lib-mint, join: toolchain/served-stream
;; byte for byte), called in-process; the key and the directory are the bash's, so either front serves a stream the
;; other minted. Not served: a library part under VS_LIB_STREAM_MIN bytes (default 65536), VS_LIB_STREAM=0, a served
;; eve stream, THE MINIMAL CORE's one window.

(defn lib-stream-bytes
  "lib_stream_bytes: the library part's byte count of the composition `comp` (at most its prelude file's size), or nil
   when it has none or it is under VS_LIB_STREAM_MIN."
  [ctx comp]
  (let [b (:lib-bytes comp)
        s (when (:pre comp) (fs/size (:pre comp)))
        v (or (env ctx "VS_LIB_STREAM_MIN") "65536")
        floor (when (re-matches #"[0-9]+" v) (parse-long v))]
    (when (and b s floor)
      (let [b (min b s)] (when (>= b floor) b)))))

(defn lib-stream-dir
  "lib_stream_dir: the stream's directory (present or not) — keyed by the stream format's version, the builder, THE
   COMPILER'S SWITCHES and the library part's bytes, as the bash keys it."
  [ctx pre-text b]
  (str (cache-home ctx) "/vs-hosts/lib-stream/"
       (.slice (sha256-hex (str "lib-v1\n" (sha-line ctx (artifact ctx))
                                (str/join (map (fn [n] (str " " n "=" (or (env ctx n) ""))) guest-switches)) "\n"
                                (sha256-hex (.slice pre-text 0 b)) "  -\n"
                                ;; THE OVERFLOW MODE (ovf-words): a throw compile's libraries are another stream.
                                ;; Nothing for the default, so every stream minted before the mode keeps its key
                                (if (= "throw" (:long-overflow ctx)) "ovf=throw\n" "")))
               0 24)))

(defn- nonempty? [p] (let [s (fs/size p)] (and s (pos? s))))

(defn- read-trim [p] (str/trim (or (fs/read-text p) "")))

(defn lib-stream-ready?
  "lib_stream_ready: does the stream at `d` stand whole."
  [d]
  (and (nonempty? (str d "/p.rec")) (nonempty? (str d "/runs")) (nonempty? (str d "/forms"))
       (fs/file? (str d "/shapes.vs")) (nonempty? (str d "/shapes.forms"))
       (let [k (parse-long (read-trim (str d "/runs")))] (boolean (and k (fs/directory? (str d "/r" (dec k))))))))

(defn- copy-tree
  "`cp -a from to` over a directory of files (a run's directory): true when every file was copied."
  [from to]
  (and (fs/mkdirs to)
       (every? (fn [nm] (let [f (str from "/" nm)]
                          (if (fs/directory? f) (copy-tree f (str to "/" nm)) (fs/copy-file f (str to "/" nm)))))
               (or (fs/list-names from) []))))

(defn- mint-dir
  "`mktemp -d <d>.mint.XXXXXX`: a new directory beside `d`, its suffix six characters as mktemp's are (the mint's
   report names it, cut at 120 bytes); its path, or nil."
  [d]
  (loop [k 0]
    (when (< k 1000)
      (let [p (str d ".mint." (.slice (sha256-hex (str (fs/unique) "/" k)) 0 6))]
        (if (fs/mkdir p) p (recur (inc k)))))))

(defn- last-line [s] (or (last (lines-of (or s ""))) ""))

(defn lib-stream-mint!
  "lib_stream_mint: runs r0 … r<k-1> of the linked compile in `lk` kept as the stream `d` — built beside its place,
   made servable by vs.toolchain.served/lib-mint over the prelude `pre` and its library part's `b` bytes, moved in whole
   (two compiles minting at once both end with one); never fails the compile."
  [ctx d lk k pre b]
  (fs/mkdirs (fs/dirname d))
  (when-let [w (mint-dir d)]
    (if-not (every? (fn [j]
                      (let [rd (str lk "/r" j) wd (str w "/r" j)]
                        (and (fs/mkdir wd)
                             (every? (fn [nm] (fs/copy-file (str rd "/" nm) (str wd "/" nm)))
                                     (filter (fn [nm] (or (= nm "p.rec") (and (str/starts-with? nm "m") (str/ends-with? nm ".wasm"))))
                                             (or (fs/list-names rd) [])))
                             (do (when-let [p (fs/read-text (str rd "/p.rec"))] (fs/append-file (str w "/p.rec") p)) true))))
                    (range k))
      (fs/rm-rf w)
      (do
        (fs/write-file (str w "/runs") (str k "\n"))
        (let [[ok log] (try [true (with-out-str (served/lib-mint w w pre b))]
                            (catch :default e [false (str (ex-message e) "\n")]))]
          (fs/write-file (str w "/mint.log") log)
          (if-not ok
            (do (errln! ctx (str "vs: compile: the library stream was not kept: " (last-line log))) (fs/rm-rf w))
            (do (when-not (fs/rename w d) (fs/rm-rf w))
                (let [l (last-line (fs/read-text (str d "/mint.log")))]
                  (errln! ctx (str "vs: compile: libraries kept for the next compile: " d " (" (.slice l 0 (min 120 (.-length l))) ")"))))))))))

(defn lib-stream
  "THE LIBRARY STREAM's decision for the windowed compile of a composition: nil (not served, not minted); {:mode :mint
   :dir :bytes}; or {:mode :serve :dir :bytes :runs :forms :shapes :comp :spd} — :comp the composition whose prelude is
   the stream's shapes and the program's own tail (written to the scratch directory :spd, preopened at /vs1-lib in
   the original prelude's place), :runs and :forms the stream's (strings), :shapes the shapes' form count."
  [ctx comp single]
  (let [pre (:pre comp)]
    (when-let [b (and pre (not single) (not= "0" (env ctx "VS_LIB_STREAM")) (not (env ctx "VS_EVE_STREAM_USE"))
                      (lib-stream-bytes ctx comp))]
      (let [pre-text (or (fs/read-text pre) "")
            d (lib-stream-dir ctx pre-text b)]
        (if-not (lib-stream-ready? d)
          {:mode :mint :dir d :bytes b}
          (let [spd (or (fs/temp-dir (tmpdir ctx) "vs-libserved") (die "compile: no scratch directory for the served prelude" 1))
                text (str (or (fs/read-text (str d "/shapes.vs")) "") (.slice pre-text b (.-length pre-text)))
                _ (fs/write-file (str spd "/pre.vs") (if (= text "") "(ns user)\n" text))
                pdir (fs/dirname pre)
                ls {:mode :serve :dir d :bytes b :spd spd
                    :runs (read-trim (str d "/runs")) :forms (read-trim (str d "/forms"))
                    :shapes (or (parse-long (read-trim (str d "/shapes.forms"))) 0)
                    :comp (assoc comp :pre (str spd "/pre.vs")
                                 :dirs (mapv (fn [[hd g]] (if (and (= g "/vs1-lib") (= hd pdir)) [spd g] [hd g])) (:dirs comp)))}]
            (errln! ctx (str "vs: compile: libraries served: " d " (" (:runs ls) " runs, " (:forms ls) " forms)"))
            ls))))))

;; ── THE JAVA PRELUDE SERVED (java_stream_decide, java_stream_dir, java_stream_ready, java_stream_mint; E15b) ─────────
;; A Clojure-dialect program that reaches no eve namespace but spells Java (Math/…, Long/…) had its Java prelude
;; (vs.interop and the class files: java_libs) compiled in front of it on every compile. Those sources are closure
;; sources (toolchain/eve-closure.txt), their records vendored and minted with eve's, so the prelude is served from its
;; records as run 0 of the link: a stream of exactly the closure sources it links against (vs.toolchain.served's
;; closure, selected from THE WHOLE STREAM: java-stream-select!), kept at <cache>/vs-hosts/eve-stream/jp-<key>. Not served when a prelude source is outside the closure, when the
;; program or a library in front of it defines a macro or calls a served one, or with the stream off (VS_EVE_STREAM=0,
;; VS_EVE_ROOT). The decision is VS_EVE_STREAM_USE in the context's environment; every later step reads it alone (the
;; java prelude's carried test, compose, the windowed compile's run 0, the source map's form base, the cache key).

(defn- records-rid
  "`git -C <tree> rev-parse HEAD:records`: the records tree's git id, or nil."
  [ctx]
  (memo ctx [:records-rid]
        (fn [] (let [r (h/proc-run ["git" "-C" (:vsroot ctx) "rev-parse" "HEAD:records"] {:in :null :out :capture :err :null})
                     o (str/trim (or (:out r) ""))]
                 (when (and (= 0 (:exit r)) (not= o "")) o)))))

(defn- eve-stream-list [ctx] (str (:vsroot ctx) "/toolchain/eve-closure.txt"))
(defn- cohost-stream-list [ctx] (str (:vsroot ctx) "/toolchain/cohost-closure.txt"))

(defn- served-listed
  "THE SERVED CLOSURE's sources as the stream serves them (vs.toolchain.records/served-order): eve's list, then the cohost
   family's. MEASURED before (K6, 2026-12-15): with eve's list alone a program's closure stream left the family out, so
   THE SESSION compiled cohost.core from source on every run — a 9-line component program was at form 4,549 after 12
   min, and usermanager's 7,523 forms (28 min, 1,943 of the slab's 2,046 regions) were mostly cohost.core's"
  [ctx]
  (into (set (lines-of (or (fs/read-text (path ctx (eve-stream-list ctx))) "")))
        (lines-of (or (fs/read-text (path ctx (cohost-stream-list ctx))) ""))))

(defn eve-stream-posture?
  "eve_stream_dir's preconditions: the stream on (VS_EVE_STREAM not 0, no VS_EVE_ROOT), its closure list, the records
   tree, eve's pin and the artifact present."
  [ctx]
  (let [v (:vsroot ctx)]
    (boolean (and (not (env ctx "VS_EVE_ROOT"))
                  (fs/file? (path ctx (eve-stream-list ctx))) (fs/directory? (path ctx (str v "/records")))
                  (fs/file? (path ctx (str v "/vendor/eve/PIN"))) (fs/file? (path ctx (artifact ctx)))))))

(defn java-stream-dir
  "java_stream_dir: the stream's directory (present or not) for the prelude sources `libs` (absolute, under the tree)."
  [ctx libs]
  (let [v (:vsroot ctx)
        rid (records-rid ctx)
        tools (sha256-hex (str (or (fs/read-text (path ctx (str v "/toolchain/records.py"))) "")
                               (or (fs/read-text (path ctx (str v "/toolchain/served-stream"))) "")
                               ;; the in-process mint itself (served-stream records), so a fix to it mints a new stream
                               (or (fs/read-text (path ctx (str v "/src/vs/toolchain/records.vs"))) "")
                               (or (fs/read-text (path ctx (str v "/src/vs/toolchain/served.vs"))) "")))]
    (str (cache-home ctx) "/vs-hosts/eve-stream/jp-"
         (.slice (sha256-hex (str "java-v1\n" (if rid (str rid "\n") (sha-line ctx (artifact ctx)))
                                  (sha-line ctx (eve-stream-list ctx)) (sha-line ctx (str v "/vendor/eve/PIN"))
                                  (if (fs/file? (path ctx (cohost-stream-list ctx))) (sha-line ctx (cohost-stream-list ctx)) "")
                                  tools "  -\n"
                                  (str/join (map (fn [l] (str (.slice l (inc (.-length v)) (.-length l)) "\n")) libs))))
                 0 24))))

(defn java-stream-ready?
  "java_stream_ready: the stream at `d` stands and every source it was made from is unchanged (`sha256sum -c` of its
   files.sha256 from the tree)."
  [ctx d]
  (and (nonempty? (str d "/p.rec")) (nonempty? (str d "/files.sha256")) (nonempty? (str d "/namespaces"))
       (fs/file? (str d "/macros")) (nonempty? (str d "/forms")) (nonempty? (str d "/run"))
       (nonempty? (str d "/mods")) (nonempty? (str (stream-whole d) "/places"))
       (every? (fn [l] (let [i (.indexOf l "  ")]
                         (and (pos? i) (= (.slice l 0 i) (file-sha ctx (str (:vsroot ctx) "/" (.slice l (+ i 2) (.-length l))))))))
               (remove (fn [l] (= l "")) (lines-of (fs/read-text (str d "/files.sha256")))))))

(declare full-stream)

(defn java-stream-select!
  "the stream of the prelude sources `libs` and all they reach, selected from THE WHOLE STREAM (vs.toolchain.served/select)
   in a directory beside `d` and moved in whole; true when the stream at `d` then stands. No record is made and nothing
   compiled: a program's first launch is not where VS's own sources are read. One that fails leaves <d>.log and says so
   on stderr."
  [ctx d libs]
  (when-let [full (full-stream ctx)]
    (fs/mkdirs (fs/dirname d))
    (when-let [w (mint-dir d)]
      (let [sd (str w "/stream") n (inc (.-length (:vsroot ctx)))
            fail (atom nil)
            log (with-out-str
                  (try (fs/mkdirs sd)
                       (served/select full sd (mapv (fn [l] (.slice l n (.-length l))) libs))
                       (catch :default e (reset! fail (ex-message e)))))]
        (if @fail
          (do (fs/write-file (str d ".log") (str log @fail "\n"))
              (errln! ctx (str "vs: no stream of the Java prelude (rc 1): " d ".log"))
              (err! ctx (render-lines (take-last 3 (lines-of (str log @fail "\n")))))
              (fs/rm-rf w)
              false)
          (do (fs/write-file (str sd "/mint.log") log)
              (when (and (fs/directory? d) (not (java-stream-ready? ctx d))) (fs/rename d (str w "/stale")))
              (fs/rename sd d)
              (fs/rm-rf w)
              (java-stream-ready? ctx d)))))))

(defn java-stream-decide
  "java_stream_decide: the stream directory that serves `file`'s Java prelude, or nil — a Clojure-dialect file whose
   prelude sources all lie in the closure, the stream standing (selected here when absent), and neither the file nor a
   library left in front of it defining a macro or calling a served one."
  [ctx file]
  (when (and (= "clj" (c/file-dialect ctx file)) (eve-stream-posture? ctx))
    (let [v (:vsroot ctx)
          ctx0 (assoc-in ctx [:env "VS_EVE_STREAM_USE"] nil)
          libs (vec (remove (fn [l] (= l "NS")) (j/java-libs ctx0 file)))
          closure (served-listed ctx)]
      (when (and (seq libs)
                 (every? (fn [l] (and (str/starts-with? l (str v "/")) (contains? closure (.slice l (inc (.-length v)) (.-length l))))) libs))
        (let [d (java-stream-dir ctx libs)]
          (when (or (java-stream-ready? ctx d) (java-stream-select! ctx d libs))
            (let [rest (c/lib-chain (assoc-in ctx [:env "VS_EVE_STREAM_USE"] d) file)
                  defm? (some (fn [f] (rd/defmacro-line? (c/own-text ctx f))) (cons file rest))]
              (when-not (or defm?
                            (= 0 (let [r (atom 1)] (with-out-str (reset! r (served/calls-macro d (mapv (fn [f] [f f]) (cons file rest))))) @r)))
                d))))))))

(defn eve-stream-dir
  "eve_stream_dir: eve's stream directory (present or not) — keyed as the bash keys it, so either front serves a stream
   the other minted: the records tree's git id (else the builder's sha256), the closure list, eve's pin, the tools."
  [ctx]
  (let [v (:vsroot ctx)
        rid (records-rid ctx)
        tools (sha256-hex (str (or (fs/read-text (path ctx (str v "/toolchain/records.py"))) "")
                               (or (fs/read-text (path ctx (str v "/toolchain/served-stream"))) "")
                               ;; the in-process mint itself (served-stream records), so a fix to it mints a new stream
                               (or (fs/read-text (path ctx (str v "/src/vs/toolchain/records.vs"))) "")
                               (or (fs/read-text (path ctx (str v "/src/vs/toolchain/served.vs"))) "")))]
    (str (cache-home ctx) "/vs-hosts/eve-stream/"
         (.slice (sha256-hex (str "records-v1\n" (if rid (str rid "\n") (sha-line ctx (artifact ctx)))
                                  (sha-line ctx (eve-stream-list ctx)) (sha-line ctx (cohost-stream-list ctx)) (sha-line ctx (str v "/vendor/eve/PIN"))
                                  tools "  -\n"))
                 0 24))))

(defn eve-stream-mint!
  "eve_stream_mint: eve's stream from the vendored records (vs.toolchain.served's records, in-process: the stream, its
   files.sha256, namespaces, THE SHAPES, eve.vsrb and THE INDEX) built in a directory beside `d` and moved in whole; true when
   the stream at `d` then stands. A mint that fails leaves <d>.log and says so on stderr."
  [ctx d]
  (let [v (:vsroot ctx)]
    (fs/mkdirs (fs/dirname d))
    (when-let [w (mint-dir d)]
      (let [sd (str w "/stream")
            fail (atom nil)
            log (with-out-str
                  (try (fs/mkdirs sd)
                       (served/records v (str v "/records") sd sd v nil)
                       (catch :default e (reset! fail e))))
            ok (nil? @fail)
            log (if ok log (str log (ex-message @fail) "\n"))]
        (if-not ok
          (do (fs/write-file (str d ".log") log)
              (errln! ctx (str "vs: eve's records make no stream (rc 1): " d ".log"))
              (err! ctx (render-lines (take-last 3 (lines-of log))))
              (fs/rm-rf w)
              false)
          (do (fs/write-file (str sd "/mint.log") log)
              (when (and (fs/directory? d) (not (java-stream-ready? ctx d))) (fs/rename d (str w "/stale")))
              (fs/rename sd d)
              (fs/rm-rf w)
              (java-stream-ready? ctx d)))))))

(defn full-stream
  "THE WHOLE STREAM: every served source's records, which a program's own stream is selected from. It is made once, at the
   factory: `vs build --run-core` makes it (VS_LINK_CORE) and lands it beside the pair as valuescript-run.stream, its `key`
   naming this tree's records as eve-stream-dir does; the engine pack carries it. Its directory; nil, said on stderr, when a
   source it was made from has been edited (the program then compiles that prelude from its sources). A launch never makes
   it: where there is none the pack is incomplete, and the launch says that"
  [ctx]
  (let [d (eve-stream-dir ctx)
        landed (path ctx (str (fs/dirname (artifact ctx)) "/valuescript-run.stream"))
        core? (= "1" (env ctx "VS_LINK_CORE"))
        ;; and THE FACTORY'S SCANS of the sources it is made from, beside it
        _ (when core? (c/memo ctx [:scans-made] (fn [] (fs/mkdirs (fs/dirname d)) (j/write-factory-scans! ctx (str d ".scans")))))
        there (filterv (fn [x] (nonempty? (str x "/index")))
                       (concat (when (= (read-trim (str landed "/key")) (fs/basename d)) [landed]) [d]))]
    (or (first (filter (fn [x] (java-stream-ready? ctx x)) there))
        (when (and core? (eve-stream-mint! ctx d)) d)
        (if (seq there)
          (do (errln! ctx (str "vs: a source of VS's own Java layer was edited: " (first there) " does not serve it")) nil)
          (die (str "vs: this install lacks VS's own compiled Java layer (" landed ", key " (fs/basename d)
                    "): a defect of the engine pack. In a source tree `vs build --run-core <dir>` makes it") 1)))))

(defn calls-served-macro?
  "does the source at f define a macro, or call one the stream directory d serves (eve-stream-decide)"
  [d f]
  (or (some? (re-find #"(^|[^\"])\(defmacro([ \t\n\r\f\v]|$)" (or (fs/read-text f) "")))
      (= 0 (let [r (atom 1)] (with-out-str (reset! r (served/calls-macro d [[f f]]))) @r))))

(defn eve-stream-decide
  "eve_stream_decide: for a program whose chain composes the vendored eve, {:use <eve's stream directory>} (selected from
   THE WHOLE STREAM when absent), with :session true when the program or a source left in front of it defines a macro or calls a served
   one (THE SESSION compiles it with eve's records INSTALLED, eve.vsrb; never eve's sources); nil when eve's records make
   no stream (served-ctx then refuses the compile, naming why: eve is never composed from its sources)."
  [ctx file]
  (when (eve-stream-posture? ctx)
    (let [;; THE PROGRAM'S CLOSURE: the stream sources the program composes with the stream off (its eve sources, by
          ;; require), served as a stream of their own — java-stream-select!'s, keyed by them — not eve's whole stream.
          ;; MEASURED (2026-11-27, docs/examples/reagami_counter/core.cljs on CP32's pair, native): it composes 31 sources, 7 of
          ;; them eve's, yet its session installed the whole stream (13,049 records) and its link wrote all of it
          ;; (31.7 MB, 241 s). A selection that fails falls back to the whole stream; VS_EVE_CLOSURE_STREAM=0 opts out.
          v (:vsroot ctx)
          listed (served-listed ctx)
          rel (fn [l] (when (str/starts-with? l (str v "/")) (.slice l (inc (.-length v)) (.-length l))))
          ;; every source the prelude composes (compose's :sources: the require chain AND the Java shims java-libs
          ;; adds — vs.interop, java.*; MEASURED: from lib-chain alone the closure left them out, and THE SESSION
          ;; recompiled their 105 namespaces from source on every compile)
          libs (when-not (= "0" (env ctx "VS_EVE_CLOSURE_STREAM"))
                 (vec (filter (fn [l] (contains? listed (rel l)))
                              (:sources (compose (assoc-in ctx [:env "VS_EVE_STREAM_USE"] nil) file false)))))
          ;; every closure is served as its own stream, a selection (each was a mint of its own until 2026-12-27: 31 sources
          ;; ~1 min, 148 of them 3 min 18 s). The rule that served a closure of more than half the list's
          ;; sources by the whole stream counted sources, not records, and the whole stream also carries the cohost
          ;; family, which THE SESSION's dev image links. MEASURED (K6, 2026-12-15, usermanager on the dev image
          ;; 4ba0fd23dbdef3c3): its closure was 153 of 268 sources but 4,468 records against the whole stream's 18,776;
          ;; the whole stream's load claimed 2,009 of the slab's 2,046 regions before the first form, and the compile
          ;; died `out of memory: no memory left in the slab` after 183-431 forms
          cd (when (seq libs) (java-stream-dir ctx libs))
          d (if (and cd (or (java-stream-ready? ctx cd) (java-stream-select! ctx cd libs))) cd (full-stream ctx))
          trace (fn [x] (when (env ctx "VS_COMPOSE_TRACE")
                          (errln! ctx (str "STREAM-TRACE libs " (count libs) "/" (count listed) " closure " (when cd (fs/basename cd))
                                           " use " (when d (fs/basename d)) " ready " (when d (java-stream-ready? ctx d)) " -> " (pr-str x))))
                  x)]
      (trace
       (when (and d (java-stream-ready? ctx d))
        (let [rest (c/lib-chain (assoc-in ctx [:env "VS_EVE_STREAM_USE"] d) file)
              macro? (or (some (fn [f] (rd/defmacro-line? (c/own-text ctx f))) (cons file rest))
                         (= 0 (let [r (atom 1)] (with-out-str (reset! r (served/calls-macro d (mapv (fn [f] [f f]) (cons file rest))))) @r)))]
          (cond (not macro?) {:use d}
                (nonempty? (str d "/eve.vsrb")) {:use d :session true}
                :else nil)))))))

(defn served-ctx
  "eve_stream_decide's part the native front serves: `ctx` with VS_EVE_STREAM_USE the stream that serves `file`'s
   compile (THE JAVA PRELUDE SERVED) or unset, decided once per file (VS_EVE_STREAM_FOR's rule). A program that reaches
   the vendored eve gets eve's stream (eve-stream-decide), or the compile is refused naming why."
  [ctx file]
  (let [ctx (table-ctx ctx)]   ; the chain below asks which namespaces the core serves: the artifact's table answers
  ;; the compile's scratch copy (VS_PROGRAM_COPY) keeps the decision made for the file it copies (VS_PROGRAM_SOURCE).
  ;; MEASURED before (2026-11-27, `vs compile` of a vs.thread program, VS_COMPOSE_TRACE): the decision for the program
  ;; ({:use <eve's stream> :session true}) was made again for the copy under /tmp, which reaches no eve (an eve
  ;; namespace resolves only for a requirer in the tree), so the copy compiled unserved: THE SESSION installed no
  ;; bundle and compiled all 105 of the chain's namespaces from source (a 1.5 MB prelude)
  (if (or (= file (:served-for ctx))
          (and (:served-for ctx) (= file (env ctx "VS_PROGRAM_COPY")) (= (:served-for ctx) (env ctx "VS_PROGRAM_SOURCE"))))
    ctx
    ;; decided with any earlier decision cleared: a served context's chain leaves out what the stream carries, so a
    ;; re-decision under it (compile-file decides on the program, compile-here again on its scratch copy) read the
    ;; vendored eve as unreached and dropped the stream. MEASURED before (2026-11-27, pair ddf671f6): a 15-line program
    ;; requiring eve.thread.pool was decided {:use <eve's stream>}, then re-decided on the copy as unserved — all 54 of
    ;; eve's namespaces composed from source into THE SESSION, 35+ min at one core, never finished
    (let [ctx (-> ctx (assoc :served-for file)
                  (assoc-in [:env "VS_EVE_STREAM_USE"] nil) (assoc-in [:env "VS_EVE_STREAM_SESSION"] nil))]
      (if (served-stream-reached? ctx file)
        ;; EVE IS PART OF VS (operator, 2026-11-27: "Eve _is_ a part of VS and should not be some switch that is turned on
        ;; or off"): a program that reaches eve links eve compiled from its records, always — no off switch, and no
        ;; fallback to eve's sources (MEASURED, that fallback: 54 eve namespaces through THE SESSION, 35+ min a program)
        (let [e (or (eve-stream-decide ctx file)
                    (die (str "compile: " file " reaches a vendored family (eve, cohost), and its records make no stream here"
                              (if (eve-stream-posture? ctx) "" " (the tree lacks toolchain/eve-closure.txt, records/, vendor/eve/PIN or the artifact)")
                              " — eve links from its records (" (eve-stream-dir ctx) ".log names a failed mint)") 70))]
          (-> ctx
              (assoc-in [:env "VS_EVE_STREAM_USE"] (:use e))
              (assoc-in [:env "VS_EVE_STREAM_SESSION"] (when (:session e) "1"))))
        (assoc-in ctx [:env "VS_EVE_STREAM_USE"] (java-stream-decide ctx file)))))))

(defn eve-stream-stage!
  "THE SERVED STREAM as run 0 of the link: its directory copied to <lk>/r0 and its modules written there, the program's windows renamed r1 … and
   joined after it (vs.toolchain.served/join, the shapes' forms dropped from the first program run, the program's forms
   numbered after the stream's) into <lk>/<stem>.rec."
  [lk stem d wins]
  (when-not (and (copy-tree d (str lk "/r0"))
                 (try (served/stage-modules! (str lk "/r0") (str lk "/r0")) true (catch :default _ false)))
    (die (str "compile: cannot stage the served stream " d) 1))
  (doseq [[i [s]] (map-indexed vector wins)] (fs/rename (str lk "/s" s) (str lk "/r" (inc i))))
  (let [n (if (nonempty? (str d "/shapes.forms")) (or (parse-long (read-trim (str d "/shapes.forms"))) 0) 0)]
    (when-not (try (served/join (str lk "/" stem ".rec") d (mapv (fn [i] (str lk "/r" (inc i) "/p.rec")) (range (count wins))) n)
                   true
                   (catch :default _ false))
      (die "compile: cannot join the served stream with the program's runs" 1))))

(defn lib-stream-stage!
  "The served stream's runs r0 … r<R-1> staged into `lk` (copied: the link only reads them), then the program's
   windows renamed after them and joined (vs.toolchain.served/join: the shapes' forms dropped from the first program
   run, the program's forms numbered after the stream's) into <lk>/<stem>.rec."
  [lk stem ls wins]
  (let [r (parse-long (:runs ls))]
    (doseq [j (range r)]
      (when-not (copy-tree (str (:dir ls) "/r" j) (str lk "/r" j))
        (die (str "compile: cannot stage the library stream " (:dir ls)) 1)))
    (doseq [[i [s]] (map-indexed vector wins)] (fs/rename (str lk "/s" s) (str lk "/r" (+ r i))))
    (when-not (try (served/join (str lk "/" stem ".rec") (:dir ls) (mapv (fn [i] (str lk "/r" (+ r i) "/p.rec")) (range (count wins))) (:shapes ls))
                   true
                   (catch :default _ false))
      (die "compile: cannot join the library stream with the program's runs" 1))))

;; ── THE MACRO ROUTE: THE SESSION AS THE COMPILE (session_route, macro_image, compile_session) ────────────────────────
;; A source that defines a user macro compiles in THE SESSION: the builder's session over a `:redef` dev image, in THE
;; MACROS POSTURE (boot.vs `session lazy macros <name>`: each defmacro loaded into the running image before the forms
;; after it, every other form emitted as a compile emits it), `load` → `emit` → `dump`, and the dump linked by the
;; compile's own link (link-stream). The bash runs it on vs-embed (wasmtime); here on the native embedder,
;; vs-embed-native (src/engine/aot: the same protocol, the image and each loaded record native objects —
;; BUILD-CUTOVER §5 C4). VS_EMBED names another embedder of the same argv (vs-embed itself, for an A/B).

(defn records-tree-id
  "`git -C <vsroot> rev-parse HEAD:records`, its first 16 hex (nil when git answers none) — the records tree a box's
   dev image is linked from, part of its name (macro_image)."
  [ctx]
  (memo ctx [:records-tree-id]
        (fn []
          (let [r (h/proc-run ["git" "-C" (:vsroot ctx) "rev-parse" "HEAD:records"] {:out :capture :err :null :in :null})
                t (str/trim (or (:out r) ""))]
            (when (and (= 0 (:exit r)) (>= (.-length t) 16)) (.slice t 0 16))))))

(defn session-image-box
  "This box's dev image directory, as the bash names it: <cache>/vs-hosts/dev-image/<the artifact's sha16>-<the records
   tree's id16, or norev>."
  [ctx]
  (str (cache-home ctx) "/vs-hosts/dev-image/" (.slice (file-sha ctx (artifact ctx)) 0 16) "-" (or (records-tree-id ctx) "norev")))

(defn- landed-image
  "the dev image landed beside the pair, <pair dir>/valuescript-dev.wasm with its .symtab — only when its sidecar
   valuescript-dev.key names THIS pair and THIS records tree: `<the artifact's sha16>-<the records tree's id16>`, the key
   session-image-box names a box's image by. nil otherwise: an image a later landing did not refresh (another builder or
   records tree) would run every session in a stale analyzer (landing lane, 2026-11-26 5:27 PM ET, the condition for
   shipping it with each landing)."
  [ctx]
  (let [d (str (fs/dirname (artifact ctx)) "/valuescript-dev.wasm")
        k (str (.slice d 0 (- (.-length d) 5)) ".key")]
    (when (and (fs/file? (path ctx d)) (fs/file? (path ctx (str (.slice d 0 (- (.-length d) 5)) ".symtab")))
               (fs/file? (path ctx k))
               (= (str/trim (or (fs/read-text (path ctx k)) ""))
                  (str (.slice (file-sha ctx (artifact ctx)) 0 16) "-" (or (records-tree-id ctx) "norev"))))
      d)))

(defn session-image
  "macro_image: the image THE SESSION of a compile runs in — VS_CLI_SESSION_IMAGE when set; else the one landed beside
   the pair (landed-image: its key names this pair and records tree); else this box's (session-image-box)/byform.wasm
   with its .symtab. nil when there is none. Not made here: an absent one is linked once by session-image-link!."
  [ctx]
  (or (env ctx "VS_CLI_SESSION_IMAGE")
      (landed-image ctx)
      (let [c (session-image-box ctx)]
        (when (and (fs/file? (str c "/byform.wasm")) (fs/file? (str c "/byform.symtab"))) (str c "/byform.wasm")))))

(defn run-core
  "THE READY-MADE CORE a program is started on from its records (vs.main.run): {:wasm its module, :run its run list's
   file (vs.toolchain.records run-lines)} — VS_RUN_CORE's module; else the one landed beside the pair,
   <pair dir>/valuescript-run.wasm (`vs build --run-core`), when its .key names this pair and records tree, as the dev
   image's does. Its list stands beside it under .run. nil when there is none"
  [ctx]
  (let [beside (fn [m x] (path ctx (str (.slice m 0 (- (.-length m) 5)) x)))
        landed (str (fs/dirname (artifact ctx)) "/valuescript-run.wasm")
        m (or (env ctx "VS_RUN_CORE")
              (when (= (str/trim (or (fs/read-text (beside landed ".key")) ""))
                       (str (.slice (file-sha ctx (artifact ctx)) 0 16) "-" (or (records-tree-id ctx) "norev")))
                landed))
        run (when m (beside m ".run"))]
    (when (and m (fs/file? (path ctx m)) (fs/file? run)) {:wasm (path ctx m) :run run})))

(defn session-image-link!
  "macro_image_link, natively: with no VS_CLI_SESSION_IMAGE and no image landed beside the pair or in this box's cache,
   the `:redef` dev image linked from the records tree in-process (vs.main.seslink: byform-link's steps, no bash or
   Python) into session-image-box, where the bash's link puts it; its path, or nil with the reason on stderr."
  [ctx]
  (seslink/link! {:run (fn [opts module args popts] (run-module ctx opts module args popts))
                  :tool (fn [name src] (vs-tool-src ctx name src))
                  :sha (fn [p] (file-sha ctx p))
                  :valid (fn [m] (native-build! ctx m))
                  :log (fn [s] (errln! ctx s))
                  :now (:now ctx)}
                 (:vsroot ctx) (session-image-box ctx)))

(defn session-image-id
  "_session_image_id (scripts/mesh-fast): the session image's identity in a compile-cache key — image:<path>:<sha16>,
   landed:<sha16>, or dev:<artifact sha16>-<records tree id16>. THE IMAGE BY ITS BYTES (2026-11-30): a named image
   (VS_CLI_SESSION_IMAGE) carries its content's sha16 beside its path — named by path alone, an image linked again at
   that path kept its key (the run cache's stats do not list the image), the hazard Perf-C measured on the bash fast
   path (docs/PERF-SCOREBOARD.md §8, 2026-11-30 3:24–3:28 AM ET: the standing module answered another image's run)."
  [ctx]
  (if-let [v (env ctx "VS_CLI_SESSION_IMAGE")]
    (str "image:" v ":" (.slice (file-sha ctx v) 0 16))
    (let [d (landed-image ctx)]
      (if d
        (str "landed:" (.slice (file-sha ctx d) 0 16))
        (str "dev:" (.slice (file-sha ctx (artifact ctx)) 0 16) "-" (or (records-tree-id ctx) ""))))))

(defn session-route?
  "session_route: does this compile take THE SESSION — VS_CLI_COMPILE=windowed never; VS_CLI_HOST=embed with
   VS_CLI_COMPILE=session always; an eve macro expanded (VS_EVE_STREAM_SESSION with VS_EVE_STREAM_USE); else THE MACRO
   ROUTE's test (macro-source?)."
  [ctx file]
  (cond (= "windowed" (env ctx "VS_CLI_COMPILE")) false
        (and (= "embed" (env ctx "VS_CLI_HOST")) (= "session" (env ctx "VS_CLI_COMPILE"))) true
        (and (env ctx "VS_EVE_STREAM_SESSION") (env ctx "VS_EVE_STREAM_USE")) true
        :else (macro-source? ctx file)))

(defn embedder
  "THE SESSION's embedder: VS_EMBED, else vs-embed-native beside the native launcher."
  [ctx]
  (or (env ctx "VS_EMBED") (str (fs/dirname (aot ctx)) "/vs-embed-native")))

(defn delta-manifest
  "THE DELTA ROWS a session loads over the pair (John 2026-12-09: \"Get incremental jar deltas working again\"): the
   hydrated release's <cache>/vs/release/delta.manifest (toolchain/release.vs hydrate: the records its chain cut after
   the pair's landing, newest body each) when it has a row and its delta.pair names THIS pair; else nil — a manifest of
   another pair's deltas is never loaded (VS_RELEASE_DELTAS=0 turns it off)"
  [ctx]
  (let [d (str (cache-home ctx) "/vs/release")
        m (str d "/delta.manifest")]
    (when (and (not= "0" (env ctx "VS_RELEASE_DELTAS")) (pos? (or (fs/size m) 0))
               (= (str/trim (or (fs/read-text (str d "/delta.pair")) "")) (file-sha ctx (artifact ctx))))
      m)))

(defn embedder-argv
  "THE SESSION's embedder as an argv head: with delta rows for this pair (delta-manifest), vs-boot beside the native
   launcher — vs-embed-native whole plus the manifest, each row's module loaded and named at the image's first read
   point (vs-boot.c, dynamic-link ABI §4.5), so the session compiles against the deltas' new bodies; else embedder"
  [ctx]
  (let [m (when-not (env ctx "VS_EMBED") (delta-manifest ctx))
        b (str (fs/dirname (aot ctx)) "/vs-boot")]
    (if (and m (fs/file? b)) [b "--manifest" m] [(embedder ctx)])))

(defn- uleb
  "[value next-position] of the unsigned LEB128 at byte `p` of `s`"
  [s p]
  (loop [p p r 0 m 1]
    (let [b (.charCodeAt s p) r (+ r (* (rem b 128) m))]
      (if (< b 128) [r (inc p)] (recur (inc p) r (* m 128))))))

(defn- uleb-skip [s p n] (loop [i 0 p p] (if (< i n) (recur (inc i) (second (uleb s p))) p)))

(defn session-moves
  "The walk of scripts/vs-session-renumber over a session dump's bytes, with pairlink's grammar: a session dump is a
   delta-flavored record stream (boot.vs $pairlink) — a tag-5 row sets the module base (base = value - k, k counting
   tag-1 records) and each tag-1 record's module file is m<base+k>.wasm in the session dir. {:moves [[j src modlen] …]
   :base b} — record j's module is m<src>.wasm, `modlen` bytes — or {:err why} for a multi-run stream or an unknown tag."
  [data]
  (let [n (.-length data)]
    (loop [pos 0 k 0 base 0 mv []]
      (if (>= pos n)
        {:moves mv :base base}
        (let [[tag pos] (uleb data pos)]
          (cond
            (= tag 0) (if (not= pos n) {:err "multi-run stream — out of scope"} (recur pos k base mv))
            (or (= tag 2) (= tag 3))
            (let [[cnt pos] (uleb data pos)
                  pos (loop [i 0 pos pos]
                        (if (< i cnt)
                          (let [[nl pos] (uleb data pos)] (recur (inc i) (uleb-skip data (+ pos nl) 2)))
                          pos))]
              (recur pos k base mv))
            (= tag 5) (let [[v pos] (uleb data pos)] (recur pos k (- v k) mv))
            (or (= tag 6) (= tag 7))
            (let [[cnt pos] (uleb data pos)] (recur (uleb-skip data pos (* cnt (if (= tag 7) 2 1))) k base mv))
            (= tag 1)
            (let [pos (uleb-skip data pos 2)
                  [nl pos] (uleb data pos)
                  [nleaf pos] (uleb data (+ pos nl))
                  pos (loop [i 0 pos pos]
                        (if (< i nleaf)
                          (let [[ln pos] (uleb data (uleb-skip data pos 1))] (recur (inc i) (+ pos ln)))
                          pos))
                  [modlen pos] (uleb data pos)]
              (recur pos (inc k) base (conj mv [k (+ base k) modlen])))
            :else {:err (str "unknown tag " tag)}))))))

(defn session-renumber
  "scripts/vs-session-renumber, ported (its Python, 72 lines): link-stream's program link reads a run's modules
   positionally (m<k>.wasm), a session dump names each record's module by its base (session-moves), so each record's
   module is copied to its program position m<j>.wasm; the stream's bytes untouched. Refused, named: what session-moves
   refuses, a module file missing or sized differently from its record. On stderr `vs-session-renumber: <n> records
   renumbered (base <b>)`, as the Python's; true, or false with the reason on stderr."
  [ctx rec ses]
  (let [walk (session-moves (or (fs/read-text rec) ""))
        bad (fn [msg] (errln! ctx (str "vs-session-renumber: " msg)) false)]
    (if-let [e (:err walk)]
      (bad e)
      (let [moves (:moves walk)
            miss (some (fn [[j src modlen]]
                         (let [sp (str ses "/m" src ".wasm") sz (fs/size sp)]
                           (cond (not (fs/file? sp)) (str "record " j ": module " sp " missing")
                                 (not= sz modlen) (str "record " j ": m" src ".wasm is " sz " B, record says " modlen))))
                       moves)]
        (if miss
          (bad miss)
          (do (doseq [[j src] moves] (fs/copy-file (str ses "/m" src ".wasm") (str ses "/.renum-" j ".wasm")))
              (doseq [[j] moves] (fs/rename (str ses "/.renum-" j ".wasm") (str ses "/m" j ".wasm")))
              (errln! ctx (str "vs-session-renumber: " (count moves) " records renumbered (base " (:base walk) ")"))
              true))))))

(defn- session-rows!
  "THE SESSION run once over the request stream: stdin the stream, stdout read as it comes, stderr into `errf`. THE
   FIRST E ROW ENDS THE SESSION, as the bash's watch ends it (an E row of any stage fails the compile; MEASURED before in
   the bash, CP18 2026-11-23: an eve `inst` E row left the prelude's `load` unanswered and every eve test walled at its
   bound). {:exit rc :rows the stdout text}
   The chunks are kept and joined once at the end, and each is scanned for an E row with only the two characters before
   it (`tail`): MEASURED before (2026-12-04, script.broker.page, a 1.32 MB stdout of ~40,000 rows arriving in small
   reads): `(str buf chunk)` per read copied the whole buffer every chunk, a compiled program keeps every copy, and the
   front ran out of its 2 GiB slab (vs-load trap) while the session it was reading compiled cleanly on its own."
  [argv stream errf]
  (let [ph (h/proc-open argv {:in :pipe :out :pipe :err :file :err-file errf})]
    (h/net-write (:in ph) stream :text)
    (h/net-close (:in ph))
    (loop [parts [] n 0 tail "" killed false]
      (let [chunk (h/net-read (:out ph) 65536 :text)]
        (if (nil? chunk)
          (do (h/net-close (:out ph))
              {:exit (:exit (h/proc-wait (:id ph))) :rows (str/join parts)})
          (let [s (str tail chunk)
                e? (and (not killed) (or (and (<= n 2) (str/starts-with? s "E ")) (str/includes? s "\nE ")))
                m (.-length s)]
            (when e? (h/proc-kill (:id ph) nil))
            (recur (conj parts chunk) (+ n (.-length chunk)) (.slice s (max 0 (- m 2)) m) (or killed e?))))))))

(defn session-bad-row?
  "a row of THE SESSION that fails a program's compile: an E row, or an X row of stages 0-3"
  [l]
  (or (str/starts-with? l "E ") (str/starts-with? l "X 0 ") (str/starts-with? l "X 1 ")
      (str/starts-with? l "X 2 ") (str/starts-with? l "X 3 ")))

(defn- session-mesh!
  "the dump in <lk>/r0 (p.rec and its modules) linked as the worker mesh's module of <stem>, renumbered first; its
   windows (r0) go beside the program in <dir>, so a trap's map can be attached then (mesh-link-map). The rc"
  [ctx lk stem dir]
  (let [ses (str lk "/r0")]
    (cond
      (not (fs/copy-file (str ses "/p.rec") (str lk "/" stem ".rec"))) 1
      (not (session-renumber ctx (str lk "/" stem ".rec") ses)) 1
      :else (do (mesh-link! ctx lk stem)
                (if (fs/file? (str lk "/" stem ".threads.wasm"))
                  (do (fs/rename ses (str dir "/r0")) 0)
                  1)))))

(defn session-link!
  "A session that has dumped, linked as the program `src` (its threads module beside it): `ses` its directory, taken.
   THE INCREMENTAL RUN's harvest is such a session: it loads the served stream, every library and the program in the
   order the compile does, and dumps. MEASURED before (2026-12-23, usermanager's first run): the harvest 9.5 min, then a
   second session over the same forms, ~12 min, for the dump the first had written"
  [ctx ses src]
  (let [stem (fs/stem (fs/basename src))
        lk (or (fs/temp-dir (tmpdir ctx) "vs-session-compile") (die "run: no scratch directory" 1))
        rc (if (fs/rename ses (str lk "/r0")) (session-mesh! ctx lk stem (fs/dirname src)) 1)]
    (when (= rc 0) (mesh-move (str lk "/" stem ".wasm") (str (fs/dirname src) "/" stem ".wasm")))
    (if (= "1" (env ctx "VS_SESSION_KEEP")) (errln! ctx (str "vs: run: session: kept " lk)) (fs/rm-rf lk))
    rc))

(defn read-rest
  "where the reader stopped, of a read error's `row` (its text ends \"(line L, col C)\", counted over `texts`, the prelude
   and then the program): \"<n> <the rest of that line, as EDN>\", n the characters of the program from there on. What the
   compile puts into a program stands before what it leaves as it was, so the program's own source has the same n. nil
   when the row says no place, or one that is not in the program"
  [row texts]
  (when-let [[_ line col] (re-find #" \(line ([0-9]+), col ([0-9]+)\)$" row)]
    (let [ls (fn [t] (str/split t #"\n" -1))
          own (ls (last texts))
          ;; counted by lines: the prelude's text is not in the count, and a place is never one text's index in another
          k (- (parse-long line) (reduce + 0 (map (fn [t] (count (ls t))) (remove nil? (butlast texts)))) 1)]
      (when (and (>= k 0) (< k (count own)))
        (let [l (nth own k)
              ;; the reader's column is in bytes, as .slice and .-length are; n is in characters, as count and subs are
              at (.slice l (min (.-length l) (dec (parse-long col))) (.-length l))]
          (str (count (str/join "\n" (cons at (drop (inc k) own)))) " " (pr-str at)))))))

(defn root-form
  "the text of `text`'s top-level form that THE SESSION's root `k` (from 0) is of. The session counts roots, the forms it
   makes of the program's: a bare defn is two (its definition and its Var's store: analyzer.vs ses-defn-store), a `do` or
   a macro's call any number. nil when a form before it could be either, or when no form starts at `k`.
   Taken for the k-th form, a root after a defn names a later form than the one that failed.
   `kept` {root n}: the definitions the session answered from their records (kept-roots), whose n records keep their roots
   (boot.vs THE CACHE). MEASURED before (2026-12-31): after an edit, a defn that failed below an unedited one was given no line"
  ([text k] (root-form text k nil))
  ([text k kept]
   (loop [fs (seq (session/split-forms text)) at 0]
     (cond (or (nil? fs) (> at k)) nil
           (= at k) (first fs)
           :else (let [n (get kept at)
                       [_ h] (re-find (if n #"^\(([^ \n\t\r]+)[ \n\t\r]" #"^\((ns|def|declare|let|println|print|prn|require|defn-?)[ \n\t\r]") (first fs))]
                   (when h (recur (next fs) (+ at (or n 1) (if (or (= h "defn") (= h "defn-")) 1 0)))))))))

(defn kept-roots
  "{root records} of the load `id`'s C rows (`C <id> <root> <records> …`): the definitions answered from their records"
  [rows id]
  (let [p (str "C " id " ")]
    (into {} (keep (fn [l] (when (str/starts-with? l p) (let [[_ k n] (re-find #"^C [0-9]+ ([0-9]+) ([0-9]+) " l)] [(parse-long k) (parse-long n)]))) rows))))

(defn compile-session
  "compile_session: THE SESSION AS THE COMPILE of the scratch copy `src` — staged in <lk>/r0 as <stem>.vs with the
   composed prelude (compose's pre.vs, staged WHOLE as vs-session-pre.vs: EVE-IN-LANDING-PLAN D13), the session run as
   `<embedder> --exec-load abi --dir <lk>/r0::/ <image> session lazy macros <stem>.vs` over [inst eve.vsrb] [load
   vs-session-pre.vs] load <stem>.vs · emit · dump · quit. Its success read from the session's own replies (a D 1 row,
   a D 3 row, p.rec written, no E row and no X row of stages 0-3 on either stream — the `quit` after a whole dump traps
   `unreachable`, rc 134, the teardown's); its dump renumbered (session-renumber), linked over the core (link-stream),
   its source map attached (r0's marks, the prelude's piece map), <stem>.wasm and <stem>.names beside `src`. The rc;
   VS_SESSION_KEEP=1 keeps the scratch dir and names it, VS_SESSION_DUMP_TO moves the session dir there instead of
   linking (THE SERVED STREAM's mint). The compile's foreign --dirs (compose foreign-dirs: the requiring file's own
   directory at /vs1-src, the working directory at /vs1-cwd) are preopened beside r0, so a :require-wasm module beside
   the source (aegis's aead.wasm) is read as the bash compile reads it — before 2026-12-05 they were not, and every
   :require-wasm program failed here: `E … cannot read \"aead.wasm\"`."
  [ctx src]
  (let [base (fs/basename src)
        stem (fs/stem base)
        dir (fs/dirname src)
        lk (or (fs/temp-dir (tmpdir ctx) "vs-session-compile") (die "compile: no scratch directory" 1))
        ses (str lk "/r0")
        done (fn [] (if (= "1" (env ctx "VS_SESSION_KEEP")) (errln! ctx (str "vs: compile: session: kept " lk)) (fs/rm-rf lk)))
        _ (when-not (and (fs/mkdirs ses) (fs/copy-file src (str ses "/" stem ".vs"))) (die (str "compile: cannot stage " src) 1))
        comp (compose ctx src)
        pre (:pre comp)
        pl (when (and pre (fs/file? pre))
             (when-not (fs/copy-file pre (str ses "/vs-session-pre.vs")) (die (str "compile: cannot stage " pre) 1))
             "vs-session-pre.vs")
        img (or (session-image ctx)
                (session-image-link! ctx)
                (do (done)
                    (die (str "compile: no macro image for THE SESSION: a user macro needs a `:redef` link of the records tree"
                              " (VS_CLI_SESSION_IMAGE, or valuescript-dev.wasm beside the pair, or " (session-image-box ctx)
                              "/byform.wasm), and none was linked (see above)") 3)))
        _ (when-not (fs/file? (path ctx img)) (done) (die (str "VS_CLI_SESSION_IMAGE: no such image: " img) 3))
        eve (env ctx "VS_EVE_STREAM_USE")
        ib (when (and eve (fs/size (str eve "/eve.vsrb")) (pos? (fs/size (str eve "/eve.vsrb"))))
             (when-not (fs/copy-file (str eve "/eve.vsrb") (str ses "/eve.vsrb")) (die "compile: cannot stage eve's bundle" 1))
             "eve.vsrb")
        ;; THE INCREMENTAL RUN's bundle (run.vs run-incremental, :inst-bundle): the program's own fresh definitions, by
        ;; their records — installed before the load, so each answers its C row and only a changed form compiles; the
        ;; dump carries their records as it carries eve's
        rb (when-let [b (:inst-bundle ctx)]
             (when-not (fs/copy-file b (str ses "/run.vsrb")) (die "compile: cannot stage the program's records bundle" 1))
             "run.vsrb")
        rq (fn [op id t] (str op " " id " " (.-length t) "\n" t))
        stream (str (if ib (rq "inst" 6 ib) "") (if rb (rq "inst" 7 rb) "") (if pl (rq "load" 5 pl) "") (rq "load" 1 (str stem ".vs"))
                    (rq "emit" 2 "") (rq "dump" 3 "") (rq "quit" 4 ""))
        errf (str lk "/err")
        r (session-rows! (vec (concat (embedder-argv ctx) ["--exec-load" "abi" "--dir" (str ses "::/")] (c/foreign-dirs ctx)
                                      [(path ctx img) "session" "lazy" "macros"] (ovf-words ctx) [(str stem ".vs")]))
                         stream errf)
        rows (lines-of (:rows r))
        erows (lines-of (or (fs/read-text errf) ""))
        rec (str ses "/p.rec")
        ;; a row's kind by its first characters, never a regex per row: MEASURED before (2026-12-19, THE INCREMENTAL
        ;; RUN of a two-line program over the served stream, gdb samples of the front): the rows of eve's installed
        ;; bundle each matched by re-find, the front's time after the session ~30 s in the regex's matcher
        has? (fn [ls pre?] (some pre? ls))
        ok (and (has? rows (fn [l] (str/starts-with? l "D 1 "))) (has? rows (fn [l] (str/starts-with? l "D 3 ")))
                (fs/file? rec) (not (has? (concat rows erows) session-bad-row?)))]
    (fs/write-file (str lk "/rows") (:rows r))
    (if-not ok
      (do (when-not (fs/file? rec)
            (errln! ctx (str "vs: session compile of " src " produced no p.rec — the session did not reach its dump (a d*.rec unit delta is not the compiled program)")))
          (err! ctx (render-lines (map (fn [l] (str "vs: compile: session: E row fails the compile: " l))
                                       (filter (fn [l] (str/starts-with? l "E ")) (concat rows erows)))))
          ;; a run's (vs.main.run/not-compiled: :report, :placed): the failed form's own text, which says where the error is
          ;; (vs.main.clj/compile-error)
          (when (or (:report ctx) (:placed ctx))
            (when-let [[row load root stage] (some (fn [l] (re-find #"^E ([15]) ([0-9]+) ([0-9]+) .*$" l)) (concat rows erows))]
              ;; the prelude's (load 5) is none of the program's forms: "" says so
              (let [t (or (fs/read-text (str ses "/" stem ".vs")) "")
                    f (cond (= load "5") "" (= stage "1") nil :else (root-form t (parse-long root) (kept-roots rows "1")))]
                (when f (err! ctx (str "vs: compile: session: form " (pr-str f) "\n")))
                (when-let [r (when (= load "1") (read-rest row [t]))] (err! ctx (str "vs: compile: session: rest " r "\n"))))))
          (err! ctx (render-lines (filter (fn [l] (re-find #"^(V|E|X|D) " l)) rows)))
          (err! ctx (render-lines (remove (fn [l] (str/starts-with? l "W ")) erows)))
          (done)
          1)
      (if-let [to (env ctx "VS_SESSION_DUMP_TO")]
        (do (when-let [m (env ctx "VS_SESSION_DUMP_MAP")]
              (when (and pre (fs/file? (str (.slice pre 0 (- (.-length pre) 3)) ".map")))
                (fs/copy-file (str (.slice pre 0 (- (.-length pre) 3)) ".map") m)))
            (let [moved (fs/rename ses to)] (done) (if moved 0 1)))
        (let [rc (cond
                   ;; THE INCREMENTAL RUN (:mesh-only): the threads module is the only link — no plain link, no plain map
                   (:mesh-only ctx) (session-mesh! ctx lk stem dir)
                   ;; THE READY-MADE CORE is one link too, and no trap frame of it is mapped: the compile's module is it.
                   ;; MEASURED before (2026-12-26): the plain link, and its source map's tool, another ten minutes
                   (= "1" (env ctx "VS_LINK_CORE"))
                   (let [rc (session-mesh! ctx lk stem dir)]
                     (if (and (= rc 0) (not (fs/copy-file (str lk "/" stem ".threads.wasm") (str lk "/" stem ".wasm")))) 1 rc))
                   (not (fs/copy-file rec (str lk "/" stem ".rec"))) 1
                   (not (session-renumber ctx (str lk "/" stem ".rec") ses)) 1
                   ;; a served eve stream's records (r0's first modules, no marks) are mapped from the records tree
                   ;; (attach-sourcemap's --records); before 2026-12-05 this link ran under VS_SOURCEMAP=0 and every
                   ;; program compiled over the served stream (aegis's client.wasm) carried no map
                   :else (let [rc (link-stream ctx lk stem)]
                           (cond (not= rc 0) rc
                                 (not (fs/file? (str lk "/" stem ".wasm"))) rc
                                 (not (attach-sourcemap ctx lk stem src pre nil)) 1
                                 :else 0)))]
          (when (and (= rc 0) (fs/file? (str lk "/" stem ".wasm")))
            (when (fs/file? (str lk "/" stem ".names")) (fs/move-file (str lk "/" stem ".names") (str dir "/" stem ".names")))
            (fs/move-file (str lk "/" stem ".wasm") (str dir "/" stem ".wasm")))
          ;; THE MESH LINK's outputs (VS_LINK_MESH=1: link-stream's mesh-link!) travel with the module, as the bash's
          ;; compile_session ends (`mesh_move`); without it a session-compiled program's threads module was removed with
          ;; the scratch dir
          (when (= rc 0) (mesh-move (str lk "/" stem ".wasm") (str dir "/" stem ".wasm")))
          (done)
          rc)))))

;; ── THE WINDOWED COMPILE (compile_windowed) ──────────────────────────────────────────────────────────────────────────

(defn- numeric-lines [s] (filter (fn [l] (re-matches #"[0-9]+" l)) (lines-of s)))

(defn- jobs [ctx nwin]
  (let [v (env ctx "VS_COMPILE_JOBS")]
    (cond (and v (re-matches #"[0-9]+" v) (pos? (parse-long v))) (parse-long v)
          (<= nwin 1) 1
          :else (let [r (h/proc-run ["getconf" "_NPROCESSORS_ONLN"] {:out :capture :err :null :in :null})
                      n (when (= 0 (:exit r)) (parse-long (str/trim (or (:out r) ""))))]
                  (if (and n (pos? n)) n 2)))))

(defn- run-windows
  "Runs the windows [[S E last?] …], `jobs` at a time, each `compile pair w<S>:<C>` in <lk>/s<S> — the last window
   first (stream 5's 6ce9f63ef8: the later a window, the longer it runs)."
  [ctx lk file base comp wins njobs]
  (let [start (fn [[s e last]]
                (let [wd (str lk "/s" s)
                      cnt (if last 1000000 (- e s))]
                  (fs/rm-rf wd) (fs/mkdirs wd) (fs/copy-file file (str wd "/" base))
                  (native-build! ctx (artifact ctx))
                  (h/proc-spawn (vec (concat [(aot ctx)] (builder-argv ctx wd "compile" nil (:dirs comp) base)
                                             [(artifact ctx) "compile" "pair" (str "w" s ":" cnt)]
                                             (ovf-words ctx) (drop 2 (:toks comp)) [base]))
                                {:out :file :out-file (str wd "/out.txt") :err :file :err-file (str wd "/err.txt") :in :null})))]
    (loop [todo (reverse wins) running {}]
      (cond
        (and (seq todo) (< (count running) njobs))
        (let [w (first todo)] (recur (rest todo) (assoc running (start w) w)))
        (seq running)
        (let [r (h/proc-wait nil) w (get running (:id r))]
          (when w (fs/write-file (str lk "/s" (first w) "/rc.txt") (str (:exit r) "\n")))   ; nil: another's child (seat.vs native!)
          (recur todo (dissoc running (:id r))))
        :else nil))))

(defn row-form
  "the text of the form an X row of stage 2 or 3 names: its second field, the form's number from 1 over the forms of
   `texts` (the prelude, then the program: the order the compile reads them in); nil when it is 0, which names none"
  [row texts]
  (when-let [[_ k] (re-find #"^X [23] ([1-9][0-9]*) " row)]
    (nth (vec (mapcat (fn [t] (session/split-forms (or t ""))) texts)) (dec (parse-long k)) nil)))

(defn- compile-windowed*
  "compile_windowed's windows: THE WINDOWED COMPILE of the source `file` (a scratch copy) — `single` one window over
   the whole file, linked over the core (THE MINIMAL CORE) — writing <stem>.wasm and <stem>.names beside it; the
   receipts on stdout and stderr as the in-process compile prints them; the rc."
  [ctx file single]
  (let [ctx (served-ctx ctx file)   ; THE SERVED STREAM: is this compile served? (read by every step below)
        use (env ctx "VS_EVE_STREAM_USE")
        dir (fs/dirname file) base (fs/basename file)
        stem (fs/stem base)
        comp0 (compose ctx file)
        ;; THE LIBRARY STREAM: served — the prelude is the stream's shapes and the program's own tail, the libraries
        ;; link from the stream's runs — or minted by this compile, its windows cut at the libraries' end
        ls (lib-stream ctx comp0 single)
        serve (when (= :serve (:mode ls)) ls)
        comp (if serve (:comp serve) comp0)
        pre (:pre comp)
        pre-text (when pre (fs/read-text pre))
        pb (if pre-text (inc (.-length pre-text)) 0)
        src (or (fs/read-text file) "")
        total (+ pb (.-length src))
        lk (or (fs/temp-dir (tmpdir ctx) "vs-windows") (die "compile: no scratch directory for the windows" 1))
        starts (vec (concat (when pre-text (form-starts 0 pre-text)) (form-starts pb src)))
        nf (count starts)
        cuts0 (vec (concat [0] (if single [] (window-cuts total (let [v (env ctx "VS_COMPILE_WINDOW_SLICE")] (if v (parse-long v) 131072)) starts)) [nf]))
        ;; minting: a cut where the libraries end (every window before it is the libraries' alone); served, no cut
        ;; inside the shapes (the join drops them from the first run)
        lsP (when (= :mint (:mode ls)) (count (filter (fn [x] (< x (:bytes ls))) starts)))
        mint (when (and lsP (pos? lsP) (< lsP nf)) ls)
        cuts (cond mint (vec (sort (distinct (conj cuts0 lsP))))
                   (and serve (pos? (:shapes serve))) (vec (filter (fn [c] (or (= c 0) (> c (:shapes serve)))) cuts0))
                   :else cuts0)
        cleanup (fn [] (fs/rm-rf lk) (when serve (fs/rm-rf (:spd serve))))
        nw (dec (count cuts))
        wins0 (vec (for [i (range nw)] [(nth cuts i) (nth cuts (inc i)) (= (inc i) nw)]))
        njobs (jobs ctx nw)
        rd! (fn [s f] (or (fs/read-text (str lk "/s" s "/" f)) ""))
        result
        (loop [wins wins0 todo wins0]
          (if (seq todo)
            (do
              (run-windows ctx lk file base comp todo njobs)
              (if-let [[s] (some (fn [w] (when (some (fn [l] (str/starts-with? l "X ")) (lines-of (rd! (first w) "err.txt"))) w)) wins)]
                (do (out! ctx (rd! s "out.txt"))
                    (err! ctx (render-lines (filter (fn [l] (re-find #"^(V|X) " l)) (lines-of (rd! s "err.txt")))))
                    ;; a run's: the failed form's own text, as a session's E row has it (compile-here)
                    (when (or (:report ctx) (:placed ctx))
                      (when-let [f (some (fn [l] (row-form l [pre-text src])) (lines-of (rd! s "err.txt")))]
                        (err! ctx (str "vs: compile: session: form " (pr-str f) "\n")))
                      (when-let [r (some (fn [l] (when (str/starts-with? l "X 1 ") (read-rest l [pre-text src]))) (lines-of (rd! s "err.txt")))]
                        (err! ctx (str "vs: compile: session: rest " r "\n"))))
                    {:rc (or (parse-long (str/trim (rd! s "rc.txt"))) 1)})
                (let [step (reduce
                            (fn [{:keys [rep todo] :as acc} [s e l :as w]]
                              (if (:stop acc)
                                acc
                                (let [ok (and (= "0" (str/trim (rd! s "rc.txt"))) (fs/file? (str lk "/s" s "/p.rec")))]
                                  (cond
                                    ok (update acc :rep conj w)
                                    (or single (<= (- e s) 1))
                                    (do (when single (out! ctx (rd! s "out.txt")))
                                        (doseq [[x] wins :when (< x s)] (err! ctx (render-lines (filter (fn [ln] (str/starts-with? ln "V ")) (lines-of (rd! x "err.txt"))))))
                                        (err! ctx (render-lines (remove (fn [ln] (re-find #"^(W|P|N) " ln)) (lines-of (rd! s "err.txt")))))
                                        (assoc acc :stop {:rc (or (parse-long (str/trim (rd! s "rc.txt"))) 1)}))
                                    :else (let [m (+ s (quot (- e s) 2))]
                                            (-> acc (update :rep conj [s m false] [m e l]) (update :todo conj [s m false] [m e l])))))))
                            {:rep [] :todo []} wins)]
                  (if (:stop step) (:stop step) (recur (:rep step) (:todo step))))))
            {:wins wins}))]
    (if (:rc result)
      (do (cleanup) (:rc result))
      (let [wins (:wins result)
            outs (map (fn [[s]] (rd! s "out.txt")) wins)
            errs (map (fn [[s]] (rd! s "err.txt")) wins)
            _ (err! ctx (render-lines (mapcat (fn [o] (filter (fn [l] (re-find #"^(RUNG-OFF|SCOPE-OPEN|UNI-GAP) " l)) (lines-of o))) outs)))
            ;; the analyzer's own trace lines (VS_ROW_TRACE: the defer hook's and the direct fold walk's decisions;
            ;; VS_F5_TRACE: the aggregation's tier a site) go to stderr too, each ONCE, in first-seen order: every window
            ;; walks the forms before its own, so one form's line repeats. This is scripts/vs-wasm-leg's 8a81a6ac67
            ;; (`grep -hE '^(VS_ROW_TRACE|VS_F5_TRACE) ' "${outs[@]}" | awk '!seen[$0]++' >&2`), moved here when the
            ;; launcher froze (2026-11-24). MEASURED before 8a81a6ac67 (2026-11-23, vanilla_main under VS_ROW_TRACE=1
            ;; VS_F5_TRACE=1): the windowed compile printed none.
            _ (err! ctx (render-lines (distinct (mapcat (fn [o] (filter (fn [l] (re-find #"^(VS_ROW_TRACE|VS_F5_TRACE) " l)) (lines-of o))) outs))))
            ;; read · analyze · ir from the LAST window: a window stops its walk at its own end (boot.vs, 2026-11-23),
            ;; so only the last (open-ended) one IRs every form and counts every root
            _ (out! ctx (render-lines (take 3 (numeric-lines (last outs)))))
            vrows (vec (mapcat (fn [e] (filter (fn [l] (str/starts-with? l "V ")) (lines-of e))) errs))
            field (fn [l k] (nth (str/split l #"[ \t]+") k nil))
            gap (some (fn [[i l]] (when (= 0 (parse-double* (field l 2))) i)) (map-indexed vector vrows))]
        (if gap
          (do (out! ctx (str (long (reduce + 0 (map (fn [l] (parse-double* (field l 2))) (take (inc gap) vrows)))) "\n"))
              (err! ctx (render-lines (concat (take (inc gap) vrows) ["L 0 1 0 0"])))
              (cleanup)
              77)
          (do (out! ctx (str (long (reduce + 0 (map (fn [o] (parse-double* (nth (vec (numeric-lines o)) 3 "0"))) outs))) "\n"))
              (err! ctx (render-lines vrows))
              (when-not single
                (errln! ctx (str "WINDOWED " (count wins) " forms=" (first (numeric-lines (first outs))) " bytes=" total
                             " peak=" (long (reduce max 0 (map (fn [l] (parse-double* (field l 3))) vrows))))))
              (cond
                use (eve-stream-stage! lk stem use wins)
                serve (lib-stream-stage! lk stem serve wins)
                :else
                (do (doseq [[i [s]] (map-indexed vector wins)] (fs/rename (str lk "/s" s) (str lk "/r" i)))
                    (fs/write-file (str lk "/" stem ".rec") "")
                    (doseq [i (range (count wins))] (fs/append-file (str lk "/" stem ".rec") (or (fs/read-text (str lk "/r" i "/p.rec")) "")))))
              (let [;; the source map's walk: a served LIBRARY STREAM's runs are mapped by the compile that minted them; THE
                    ;; SERVED STREAM's run 0 (records: no position marks) is not walked — the program's runs, numbered after
                    ;; the stream's forms (attach_begin's rule)
                    fb (cond (and use (fs/file? (str lk "/r0/names")) (nonempty? (str lk "/r0/forms"))) {:runs 1 :forms (read-trim (str lk "/r0/forms"))}
                             serve {:runs (parse-long (:runs serve)) :forms (:forms serve)})
                    rc (link-stream (if fb (assoc ctx :form-base fb) ctx) lk stem)
                    ;; the runs the stream keeps: every window that ends at or before the libraries' end
                    lsk (when mint (count (take-while (fn [[_ e]] (<= e lsP)) wins)))]
                (when (and (= rc 0) mint (pos? lsk))
                  (lib-stream-mint! ctx (:dir mint) lk lsk (:pre comp0) (:bytes mint))
                  (when-let [a (:lib-minted ctx)] (reset! a (:dir mint))))
                (cond
                  (not= rc 0) (do (cleanup) rc)
                  (or (some (fn [l] (str/starts-with? l "R ")) (lines-of (fs/read-text (str lk "/link.err"))))
                      (not (fs/file? (str lk "/" stem ".wasm"))))
                  (do (cleanup) (die (str "compile: the stream's link wrote no program " stem ".wasm — this artifact's pairlink has no `program` flavor") 65))
                  (not (attach-sourcemap ctx lk stem file pre fb)) (do (cleanup) 1)
                  :else
                  (do (when-not (fs/move-file (str lk "/" stem ".wasm") (str dir "/" stem ".wasm"))
                        (die (str "compile: cannot write " dir "/" stem ".wasm") 1))
                      (when (fs/file? (str lk "/" stem ".names")) (fs/move-file (str lk "/" stem ".names") (str dir "/" stem ".names")))
                      (mesh-move (str lk "/" stem ".wasm") (str dir "/" stem ".wasm"))
                      (cleanup)
                      0)))))))))

(defn compile-windowed
  "compile_windowed: a source THE MACRO ROUTE sends to THE SESSION (session-route?) compiles there (compile-session);
   every other one in THE WINDOWED COMPILE's windows (compile-windowed*). The rc.

   ONE PROGRAM, ONE MODULE, whatever the cache holds. A compile that MINTS its library stream links the libraries from
   its own windows; every later compile is SERVED from the stream and links them from its runs, and the two modules
   differ: MEASURED 2026-12-03 9:25 PM ET (092e1e85ec4, linux-x86_64): src/repl/repl.vs minting, 15,687,728 B (sha256
   86717ddb, vs-repl/complete and vs-repl/prompt defined twice, its anonymous forms numbered from form464); served at 1,
   2 and 4 threads, 15,435,457 B every time (eb5bb4f6, each once, from form479). A module of other bytes is other C:
   John's Mac compiled 1,080 of the REPL's 1,339 C files after the T5 (1) landing where this box's served REPL differed
   from the last one in 107, and a client's first compile missed the pack's prebuilt module. So a compile that mints
   compiles again, served, and that is its module: the minting pass's receipts are dropped unless it is the answer
   (it failed, or the stream did not stand). The second pass costs one served compile, once per library part
   (13-82 s for the REPL here)."
  [ctx file single]
  (if (session-route? ctx file)
    (compile-session ctx file)
    (let [minted (atom nil)
          ko (atom "")
          ke (atom "")
          rc (try (compile-windowed* (assoc ctx :lib-minted minted :sink-out ko :sink-err ke) file single)
                  (catch :default e (out! ctx @ko) (err! ctx @ke) (throw e)))]
      (if (and (= rc 0) @minted (lib-stream-ready? @minted))
        (compile-windowed* (dissoc ctx :lib-minted) file single)
        (do (out! ctx @ko) (err! ctx @ke) rc)))))

(defn parse-double*
  "awk's numeric reading of a field: its leading number, 0 when none."
  [s]
  (if-let [m (re-find #"^[-+]?[0-9]+(\.[0-9]+)?" (or s ""))]
    (parse-double (if (string? m) m (first m)))
    0))

;; ── compile_here ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn git-prefetch
  "git_prefetch: every git dependency of the file and of its libraries fetched (`git clone` into
   ${VS_HOME:-~/.valuescript}/gitlibs, once per repository and pin) and its source root appended to VS_GIT_ROOTS; the
   context, or a die 3 naming the dependency that cannot be fetched."
  [ctx file]
  (loop [ctx ctx]
    (let [roots (set (fs/colon-fields (env ctx "VS_GIT_ROOTS")))
          deps (distinct (mapcat (fn [f] (c/git-deps ctx f)) (cons file (c/lib-chain ctx file))))
          new (reduce (fn [acc [_ repo pin]]
                        (let [r (git-fetch-root ctx repo pin)]
                          (if (or (contains? roots r) (some (fn [x] (= x r)) acc)) acc (conj acc r))))
                      [] deps)]
      (if (empty? new)
        ctx
        (recur (-> ctx (assoc-in [:env "VS_GIT_ROOTS"] (str/join ":" (concat (fs/colon-fields (env ctx "VS_GIT_ROOTS")) new)))
                   (assoc :memo (atom {}))))))))

(defn git-fetch-root
  "git_fetch_root: the fetched tree's source root (its src/ when it has one); `git` is the host program kept."
  [ctx repo pin]
  (let [home (str (or (env ctx "VS_HOME") (str (or (env ctx "HOME") "/tmp") "/.valuescript")) "/gitlibs")
        repo (if (re-find #"^\.\.?(/|$)" repo) (fs/absolute (or (env ctx "VS_SOURCE_DIR") (:pwd ctx)) repo) repo)
        nm (-> (fs/basename (fs/strip-one-slash repo)) (str/replace #"\.git$" "") (str/replace #"[^A-Za-z0-9._-]" "_"))
        dir (str home "/" nm "-" (.slice (sha256-hex repo) 0 8) "/" (if (= pin "") "HEAD" pin))]
    (when-not (fs/file? (str dir "/.vs-fetched"))
      (fs/mkdirs (fs/dirname dir))
      (let [tmp (str dir ".tmp." (fs/unique))
            r (h/proc-run ["git" "clone" "--quiet" repo tmp] {:env {:GIT_TERMINAL_PROMPT "0"} :out :null :err :capture :in :null})
            r (if (and (= 0 (:exit r)) (not= pin ""))
                (h/proc-run ["git" "-C" tmp "checkout" "--quiet" pin] {:out :null :err :capture :in :null})
                r)]
        (when-not (= 0 (:exit r))
          (fs/rm-rf tmp)
          (die (str "git dependency " repo (if (= pin "") "" (str " at " pin)) ": cannot be fetched ("
                    (str/replace (let [e (or (:err r) "")] (.slice e 0 (min 300 (.-length e)))) "\n" " ") ")") 3))
        (fs/rm-rf (str tmp "/.git"))
        (fs/write-file (str tmp "/.vs-fetched") "")
        (fs/rm-rf dir)
        (when-not (fs/rename tmp dir) (die (str "git dependency " repo ": cannot write " dir) 3))))
    (if (fs/directory? (str dir "/src")) (str dir "/src") dir)))

(defn compile-here
  "compile_here: the compile of the scratch copy `src` — THE WINDOWED COMPILE past the threshold, else THE MINIMAL
   CORE's one window when the core links, else in-process (the builder's own `compile link`); <stem>.wasm and
   <stem>.names beside `src`, the receipts on stdout and stderr; the rc."
  [ctx src]
  (let [ctx (table-ctx (git-prefetch ctx src))]
    (cond
      :else
      ;; THE SERVED STREAM: is this compile served? (before the chain is walked) — eve's stream for a program that
      ;; composes the vendored eve (eve-stream-decide; eve always links from its records), the Java prelude's for a
      ;; Clojure one. MEASURED before: the native front refused every eve program (rc 69, "waits on the stream's
      ;; port"), and `vs inspect` compiled its dashboard with the stream off — all of eve's sources in THE SESSION,
      ;; past a 300 s bound on this box (2026-11-26 8:15 AM ET)
      (let [ctx (served-ctx ctx src)]
       (or (missing-ns-row ctx src)
          (let [comp (compose ctx src)
                bytes (+ (or (fs/size src) 0) (if (:pre comp) (inc (or (fs/size (:pre comp)) 0)) 0))
                wb (let [v (env ctx "VS_COMPILE_WINDOW_BYTES")] (if v (parse-long v) 327680))]
            (cond
              ;; a SERVED compile (VS_EVE_STREAM_USE) is windowed: only the windowed link joins the stream as run 0, and
              ;; the chain (compose) already left out every namespace the stream carries. MEASURED before (the bash front,
              ;; 2026-11-24, c393951486): an artifact with no core of its own (core-usable? false) compiled
              ;; `(:require [vs.mmap] [eve.tally])` in-process, rc 0 with `unresolved callee vs.mmap/reserve!`, and the run
              ;; tripped `RUN-TRIP form 45 vs.mmap/reserve!`
              (env ctx "VS_EVE_STREAM_USE") (compile-windowed ctx src false)
              (> bytes wb) (compile-windowed ctx src false)
              (core-usable? ctx) (compile-windowed ctx src true)
              ;; THE MESH LINK WITHOUT A CORE: the in-process compile below (the builder's own `compile link`) writes no
              ;; record stream, so no mesh link can follow it, and run.vs mesh-run then dies (exit 70, "the build's mesh
              ;; link wrote no threads module"). The windowed compile links over the builder when no core is usable
              ;; (link-stream → link-builder) and runs the mesh link after it. MEASURED before (pair 95dacd8c7b9c0544
              ;; copied without its core, 2026-12-09 7:15–7:20 PM ET, /root/work/n3/mesh): `vs run` of a two-line
              ;; program exited 70 with the core absent; the same pair beside its core ran it (rc 0)
              (= "1" (env ctx "VS_LINK_MESH")) (compile-windowed ctx src false)
              :else
              (let [r (run-module ctx (builder-argv ctx (fs/dirname src) "compile" nil (:dirs comp) (fs/basename src))
                                  (artifact ctx) (concat ["compile"] (ovf-words ctx) (:toks comp) [(fs/basename src)])
                                  {:out (if (:sink-out ctx) :capture :inherit) :err :capture :in :null})
                    _ (when (:sink-out ctx) (out! ctx (:out r)))
                    stem (str (fs/dirname src) "/" (fs/stem (fs/basename src)))]
                (unres-policy ctx (or (:err r) "") (:exit r) (str stem ".wasm") (str stem ".names"))))))))))

;; ── validation, the compile cache ────────────────────────────────────────────────────────────────────────────────────

(defn validate-module
  "validate_module: the linked module compiled once by the native engine (`<aot> --build`: the native counterpart of
   the bash's `wasmtime compile`, which refuses a module the engine cannot load) — the object it builds is the one a
   run of the module loads (vs-aot's cache law: the module's bytes). On a refusal: the failing function by index and by
   its names entry, the engine's first error line, on stderr; false."
  [ctx m names]
  (let [r (aot-build ctx m)]
    (if (= 0 (:exit r))
      (do (when-let [mm (:memo ctx)] (swap! mm assoc [:built m (fs/size m) (fs/mtime m)] true))
          true)
      (let [o (str (:out r) (:err r))
            fnum (second (re-find #"function\[([0-9]+)\]" o))
            nm (when (and fnum (fs/file? names))
                 (some (fn [l] (let [p (str/split l #"\t")] (when (= (first p) fnum) (second p)))) (lines-of (fs/read-text names))))
            why (or (some (fn [l] (when (re-find #"rror" l) (.slice l 0 (min 200 (.-length l))))) (lines-of o))
                    (str "the native engine's build exited " (:exit r)))]
        (errln! ctx (str "vs: compile: the linked module does not validate: function[" (or fnum "?") "]" (if nm (str " " nm) "") ": "
                         why " (left at " m ")"))
        false))))

(defn compile-cache-key
  "compile_cache_key: the SHA-256 of every input of the compile — the program, its chain, the composed prelude, THE
   REPL MODE's engine, the builder, the core and its module index, this front, the flags, THE COMPILER'S SWITCHES and
   the name the source map gives the program (`smsrc`)."
  [ctx file flags smsrc]
  (let [comp (compose ctx file false)
        repl? (repl-mode? ctx file)
        v (:vsroot ctx)]
    (sha256-hex
     (str "vs-main-compile-cache-v1\nprogram\n" (sha-line ctx file)
          "libs\n" (str/join (map (fn [l] (sha-line ctx l)) (filter (fn [l] (c/file? ctx l)) (c/lib-chain ctx file))))
          (if (:pre-text comp) (str "prelude\n" (sha256-hex (:pre-text comp)) "  -\n") "")
          (if repl? (str "repl-libs\n" (str/join (map (fn [l] (sha-line ctx l)) (conj (c/lib-chain ctx (str v "/src/vs/repl/embed.vs")) (str v "/src/vs/repl/embed.vs"))))) "")
          "builder\n" (sha-line ctx (artifact ctx))
          "core-surface" (c/core-surface-key ctx) " " (boolean (c/core-surface? ctx file)) "\n"
          ;; a program THE SESSION compiles is compiled by the session image's analyzer: its identity is in the key
          (if (session-route? ctx file) (str "session-image " (session-image-id ctx) "\n") "")
          "eve-stream=" (if-let [u (env ctx "VS_EVE_STREAM_USE")] (fs/basename u) "none") "\n"
          (if (c/file? ctx (core ctx)) (str "core\n" (sha-line ctx (core ctx))) "no-core\n")
          (if (c/file? ctx (core-modules-file ctx)) (str "modules\n" (sha-line ctx (core-modules-file ctx))) "")
          "launcher\n" (launcher-id ctx) "\n"
          "flags " (pr-str flags) " repl=" (or (env ctx "VS_REPL") "") " linkcore=" (or (env ctx "VS_LINK_CORE") "1")
          " sourcemap=" (or (env ctx "VS_SOURCEMAP") "1") " smembed=" (or (env ctx "VS_SOURCEMAP_EMBED") "")
          " smhyd=" (or (env ctx "VS_SOURCEMAP_HYDRATE") "") " smrec=" (or (env ctx "VS_SOURCEMAP_RECORDS") "") " uniframe=" (or (env ctx "VS_UNI_FRAME") "")
          " wbytes=" (or (env ctx "VS_COMPILE_WINDOW_BYTES") "") " wslice=" (or (env ctx "VS_COMPILE_WINDOW_SLICE") "")
          " unres=" (or (env ctx "VS_UNRESOLVED") "warn") "\n"
          ;; THE MESH LINK: a compile that asks for the link's threads output is another entry
          (if (= "1" (env ctx "VS_LINK_MESH")) "mesh-link\n" "")
          "switches" (str/join (map (fn [n] (str " " n "=" (or (env ctx n) ""))) guest-switches)) "\n"
          ;; the map's `sources` names the file as the output's directory reaches it, so that name is the module's too
          (if (not= "0" (env ctx "VS_SOURCEMAP")) (str "map-source=" smsrc "\n") "")))))

(defn compile-cache-root [ctx] (str (cache-home ctx) "/vs/compile"))

(defn compile-cache-get
  "compile_cache_get: the entry's module and names copied to `dest` / `names`; true on a hit."
  [ctx key dest names]
  (let [d (str (compile-cache-root ctx) "/" key)]
    (and (not= "0" (env ctx "VS_COMPILE_CACHE"))
         (fs/file? (str d "/out.wasm"))
         (fs/copy-file (str d "/out.wasm") dest)
         (or (not (fs/file? (str d "/out.names"))) (fs/copy-file (str d "/out.names") names))
         ;; THE MESH LINK's outputs, both or neither (the key carries VS_LINK_MESH)
         (let [t (str (.slice dest 0 (- (.-length dest) 5)) ".threads")]
           (if (and (fs/file? (str d "/out.threads.wasm")) (fs/file? (str d "/out.threads.wasm.tcb.json")))
             (and (fs/copy-file (str d "/out.threads.wasm") (str t ".wasm"))
                  (fs/copy-file (str d "/out.threads.wasm.tcb.json") (str t ".wasm.tcb.json"))
                  (if (fs/file? (str d "/out.threads.names")) (fs/copy-file (str d "/out.threads.names") (str t ".names")) (do (fs/unlink (str t ".names")) true)))
             (do (fs/unlink (str t ".wasm")) (fs/unlink (str t ".wasm.tcb.json")) (fs/unlink (str t ".names")) true))))))

(defn compile-cache-put
  "compile_cache_put: the module, its names and the compile's receipts kept under the key (built beside, moved in whole), then the cache
   trimmed to its newest 64 entries when it holds more than 80."
  ([ctx key dest names] (compile-cache-put ctx key dest names nil))
  ([ctx key dest names receipts]
  (when (and (not= "0" (env ctx "VS_COMPILE_CACHE")) key (fs/file? dest))
    (let [root (compile-cache-root ctx)
          tmp (str root "/.tmp." key "." (fs/unique))]
      (fs/rm-rf tmp)
      (when (and (fs/mkdirs tmp) (fs/copy-file dest (str tmp "/out.wasm")))
        (when (fs/file? names) (fs/copy-file names (str tmp "/out.names")))
        ;; the compile's receipts (stdout, stderr), which a hit prints (compile-file*, G17)
        (when receipts
          (fs/write-file (str tmp "/receipts.out") (or (:out receipts) ""))
          (fs/write-file (str tmp "/receipts.err") (or (:err receipts) "")))
        (let [t (str (.slice dest 0 (- (.-length dest) 5)) ".threads")]
          (when (and (fs/file? (str t ".wasm")) (fs/file? (str t ".wasm.tcb.json")))
            (if (and (fs/copy-file (str t ".wasm") (str tmp "/out.threads.wasm"))
                     (fs/copy-file (str t ".wasm.tcb.json") (str tmp "/out.threads.wasm.tcb.json")))
              (when (fs/file? (str t ".names")) (fs/copy-file (str t ".names") (str tmp "/out.threads.names")))
              (fs/rm-rf tmp))))
        (when-not (and (fs/directory? tmp) (fs/rename tmp (str root "/" key))) (fs/rm-rf tmp))
        (let [es (remove (fn [nm] (str/starts-with? nm ".")) (or (fs/list-names root) []))]
          (when (> (count es) 80)
            (doseq [e (drop 64 (sort-by (fn [e] (- (or (fs/mtime (str root "/" e)) 0))) es))]
              (fs/rm-rf (str root "/" e))))))))))

;; ── the verb: vs compile (cli_compile) ───────────────────────────────────────────────────────────────────────────────

(defn aot-compile
  "aot_compile: --aot, machine code at build time — here the native object `<aot> --build` makes of the module (vs-aot's
   cache law keys it by the module's bytes; the bash's is <out>.cwasm, wasmtime's). A build that fails ends the compile,
   exit 67, with the engine's last words."
  [ctx m]
  (let [r (aot-build ctx m)]
    (when-not (= 0 (:exit r))
      (let [o (str (:out r) (:err r))]
        (die (str "compile --aot: the native engine could not build " m ": " (.slice o (max 0 (- (.-length o) 300)) (.-length o))) 67)))))

(defn print-sources
  "`vs compile <file> --print-sources`: every source the compile of `file` composes — clojure.test's runtime when
   the file names it, the libraries compose_argv puts in front (THE JAVA, CLJS and REPL preludes, the JS aliases, the
   default modules among them), the sources of the carried namespaces whose value defs it composes — then the file,
   absolute, one a line."
  [ctx file]
  (let [ctx (table-ctx ctx)
        f (fs/abs-file (:pwd ctx) file)
        comp (compose (assoc-in ctx [:env "VS_SOURCE_DIR"] (fs/dirname f)) f false)]
    (render-lines (map (fn [p] (fs/absolute (:pwd ctx) p)) (:sources comp)))))

(defn compile-file
  "cli_compile's work for the parsed verb: `file` compiled into :out (default <stem>.wasm beside it) and its names —
   the compile cache first, then a scratch copy compiled (compile_here), moved, validated, attached (--debug), kept in
   the cache, precompiled (--aot: `<aot> --build`). With :quiet nothing is printed: the compile's stderr (its rows, the
   link's, a refusal) is captured into :log, which a caller prints on its stderr, and the stage receipts (stdout) into
   :receipts, apart — R1 G18: one capture for both put the read receipt (`2`, the forms read) on a failed `vs run`'s
   stderr above its `X 2 …` row. {:exit n :log s :receipts s}."
  [ctx file opts]
  (if (:quiet opts)
    (let [k (atom "")
          ko (atom "")
          r (try (compile-file (assoc ctx :sink-out ko :sink-err k) file (dissoc opts :quiet))
                 (catch :default e (if-let [x (:vs.main/exit (ex-data e))] {:exit x :log (str (ex-message e) "\n")} (throw e))))]
      (assoc r :log (str @k (or (:log r) "")) :receipts @ko))
    (compile-file* ctx file opts)))

(defn- compile-file*
  [ctx file opts]
  (let [dir (or (fs/cd-pwd (:pwd ctx) (fs/dirname file)) (die (str "no such program file: " file) 2))
        base (fs/basename file)
        stem (fs/stem base)
        dest (if (:out opts) (path ctx (:out opts)) (str dir "/" stem ".wasm"))
        names (str (if (str/ends-with? dest ".wasm") (.slice dest 0 (- (.-length dest) 5)) dest) ".names")
        ;; THE OVERFLOW MODE (ovf-words): `vs compile --long-overflow throw` (the verb's option) or the run's own
        ;; (the context's). It is one of the flags the cache key hashes, only when it is throw: a default compile's
        ;; flags gain nothing (its key moves only with what it always moved with, the front's own sources among them)
        ovf (when (= "throw" (or (:long-overflow opts) (:long-overflow ctx))) "throw")
        ctx (-> ctx (assoc-in [:env "VS_SOURCE_DIR"] dir)
                (cond-> ovf (assoc :long-overflow ovf))
                (cond-> (not ovf) (dissoc :long-overflow))
                (cond-> (:repl opts) (assoc-in [:env "VS_REPL"] "1"))
                (cond-> (:no-repl opts) (assoc-in [:env "VS_REPL"] "0")))
        validate (if (:validate opts) true (not= "0" (env ctx "VS_COMPILE_VALIDATE")))
        flags (cond-> {:smap (boolean (:sourcemap opts)) :debug (boolean (:debug opts)) :validate validate}
                ovf (assoc :long-overflow ovf))
        _ (check-env* ctx)
        ;; THE SERVED STREAM, before the key: the key's chain and prelude are the served compile's. Decided on the TABLED
        ;; context: untabled, core-serves-ns? answers false, so a vs-dialect `clojure.string` resolved to Clojure's
        ;; distribution under vendor/cohost/ and read as reaching the vendored family. MEASURED before (K6, 2026-12-15
        ;; 1:46 AM ET, the merged tree): `vs compile toolchain/attach-sourcemap.vs` (VS_CORE=vs) composed 0 of the stream's
        ;; 268 sources yet linked eve's whole stream, and its pairlink stopped `die 83` (a link table full), rc 83 —
        ;; session-start too, so `vs build` could not harvest
        ctx (served-ctx (table-ctx ctx) (str dir "/" base))
        ;; the map's source: the file as the output's directory reaches it, unless the caller names it
        ;; (VS_SOURCEMAP_SOURCE: the bash's cli_mesh names the program so)
        smsrc (or (env ctx "VS_SOURCEMAP_SOURCE") (fs/relative (fs/dirname dest) (str dir "/" base)) base)
        key (when (not= "0" (env ctx "VS_COMPILE_CACHE")) (compile-cache-key ctx (str dir "/" base) flags smsrc))]
    (if (and key (compile-cache-get ctx key dest names))
      ;; a hit prints the receipts the compile that made the entry printed (R1 G17: a cached compile printed nothing,
      ;; where docs/build.md documents a receipt per stage and the link's L row) — an entry from before them prints none
      (let [d (str (compile-cache-root ctx) "/" key)]
        (when (fs/file? (str d "/receipts.out")) (out! ctx (or (fs/read-text (str d "/receipts.out")) "")))
        (when (fs/file? (str d "/receipts.err")) (err! ctx (or (fs/read-text (str d "/receipts.err")) "")))
        (when (:aot opts) (aot-compile ctx dest))
        {:exit 0 :log ""})
      (let [tmp (or (fs/temp-dir (tmpdir ctx) "vs-compile") (die "compile: no scratch directory" 1))
            src (str tmp "/" base)
            ;; THE DEFAULT CORE: the copy is the text the compose reads (vs.main.compose/core-surface-text: cohost.core's
            ;; functions referred into a source on the surface); off it, the file's bytes
            _ (when-not (let [o (str dir "/" base)
                              t (fs/read-text o)
                              s (when t (c/read-source ctx o))]
                          (if (and s (not= s t)) (fs/write-file src s) (fs/copy-file o src)))
                (die (str "compile: cannot copy " file " into " tmp) 1))
            ctx (-> ctx (assoc-in [:env "VS_PROGRAM_COPY"] src) (assoc-in [:env "VS_PROGRAM_SOURCE"] (str dir "/" base)))
            _ (when (repl-mode? ctx src)
                (fs/write-file src (str (fs/read-text src) "\n(vs.repl.embed/repl-if-asked!)\n")))
            cctx (-> ctx (assoc-in [:env "VS_SOURCEMAP_SOURCE"] smsrc)
                     (assoc-in [:env "VS_SOURCEMAP_CONTENT"] (when (:sourcemap opts) src)))
            ;; the receipts, teed: printed as the compile ends and kept with the cache entry for a hit to print (G17)
            tout (atom "")
            terr (atom "")
            rc (compile-here (assoc cctx :sink-out tout :sink-err terr) src)
            _ (do (out! ctx @tout) (err! ctx @terr))
            produced (str tmp "/" stem ".wasm")]
        (cond
          (not= rc 0) (do (fs/rm-rf tmp) {:exit rc})
          (not (fs/file? produced))
          (do (fs/rm-rf tmp) (die (str "compile: the artifact completed (rc 0) but wrote no " stem ".wasm — the compile contract (scripts/vs-wasm-leg --help) is unmet by this artifact") 65))
          :else
          (do (when-not (fs/move-file produced dest) (fs/rm-rf tmp) (die (str "compile: cannot write " dest) 1))
              (when (fs/file? (str tmp "/" stem ".names"))
                (when-not (fs/move-file (str tmp "/" stem ".names") names) (fs/rm-rf tmp) (die (str "compile: cannot write " names) 1)))
              (mesh-move produced dest)   ; THE MESH LINK's outputs (VS_LINK_MESH=1), when the link wrote them
              (fs/rm-rf tmp)
              (cond
                (and validate (not (validate-module ctx dest names))) {:exit 66}
                :else
                (do (when (:debug opts) (attach-names ctx "compile --debug" dest names dest))
                    (when key (compile-cache-put ctx key dest names {:out @tout :err @terr}))
                    (when (:aot opts) (aot-compile ctx dest))
                    {:exit 0}))))))))

(defn attach-names
  "attach_names: the debug copy — the module's bytes and one name section from its names (toolchain/attach-names.vs,
   compiled once as a tool) written to `out`."
  [ctx label m names out]
  (let [tool (or (vs-tool ctx "attach-names") (die (str label ": the attach-names tool (toolchain/attach-names.vs) did not compile") 1))
        tmp (str out ".debug." (fs/unique))
        r (run-module ctx ["--dir" "/::/"] tool [m names "-o" tmp] {:out :capture :err :capture :in :null})]
    (if (and (= 0 (:exit r)) (fs/rename tmp out))
      true
      (do (fs/unlink tmp) (die (str label ": cannot attach " names " (" (let [o (str/trim (str (:out r) (:err r)))] (if (= o "") "no output" o)) ")") 1)))))
