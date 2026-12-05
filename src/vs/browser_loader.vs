;; browser_loader.vs — the browser namespace loader: source of truth
;; (ns vs.browser-loader). Delivery: committed
;; cold-boot artifact browser_loader_boot_artifact.mjs — regenerate
;; after any edit here:
;;   node scripts/gen-ir-boot-artifact.mjs --target browser_loader
;;
;; WHAT THIS IS. The thin browser embedder: namespace
;; resolution over fetch'd sources, the browser-safe BUILTINS rows
;; (vs.replicant / vs.nexus / clojure.test / the minimal clojure.string
;; shim), precompiled-module fast path, and the compile+eval delegation.
;; Deployed apps import it BY URL (/valuescript/browser_loader.js —
;; mirror core-worker, aegis chat boot, veil boot + core-worker, script
;; broker boot + parse-worker); this module's artifact keeps that URL
;; contract.
;;
;; ASYNC AS .then CHAINS THROUGHOUT (facade targets refuse hasAwait):
;; require's sequential dep loading, the precompiled candidate walk and
;; findAndRead's candidate walk are index-carrying step recursions; the
;; loading-set release rides Promise.prototype.finally. Promise
;; contracts are identical to the JS async fns'.
;;
;; HOST REACH: the ch-surface-js bare-reference thunk (it hands this ns
;; the core-surface module the artifact already imports) + the two
;; stdlib register wires (marshal-only; replicant/nexus are stdlib .js
;; by design, rule 4a).
;; jitEvalProgram rides the vs.jit-host dep-link; the slab-forms
;; bracket rides vs.form-runtime. (The JS original's isList/isSym
;; head-guard is NOT carried — see -bl-extract-deps.)

(ns vs.browser-loader)

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  -bl-require)

(def ch-surface-js nil)
(def replicant-register-js nil)
(def nexus-register-js nil)

(defn- -bl-fn? [x] (instance? js/Function x))
(defn- -bl-undef? [x] (js/Object.is x js/undefined))
(defn- -bl-str? [x]
  (if (nil? x)
    false
    (if (js/Object.is (js/Object x) x)
      false
      (js/Object.is (.-constructor (js/Object x)) js/String))))

;; ── the browser-safe BUILTINS rows ───────────────────────────────

;; vs.replicant — preload vs.html through the loader (renderToString /
;; renderToDom resolve vs.html/render from $ns), then register.
(defn- -bl-replicant-row [rt req]
  (if (js/Boolean req)
    (.then (req "vs.html" rt) (fn [_r] (replicant-register-js rt)))
    (do (replicant-register-js rt) (js/Promise.resolve nil))))

;; clojure.test — deftest/is/are/testing are built-in macros; this row
;; installs use-fixtures + the pass/fail reporting cells.
(defn- -bl-clojure-test-row [runtime]
  (do (set! (.-use_fixtures runtime)
            (fn [& args]
              (let [fixtures (.slice args 1)
                    n (.-length fixtures)]
                (loop [i 0]
                  (if (< i n)
                    (do (let [f (vs.core/aget fixtures i)]
                          (if (-bl-fn? f)
                            (try
                              (f (fn []
                                   (let [e (js/Error. "valuescript-fixture-abort")]
                                     (do (set! (.-_vsFixtureAbort e) true)
                                         (throw e)))))
                              ;; the JS swallowed every throw here (abort
                              ;; and non-abort arms both fell through).
                              (catch :default _e nil))))
                        (recur (+ i 1))))))))
      (if (nil? (.-$ns runtime)) (set! (.-$ns runtime) (js/Object.)))
      (let [$ns (.-$ns runtime)]
        (do (vs.core/aset $ns "clojure.test/use-fixtures" (.-use_fixtures runtime))
            (let [results (js/Object.)
                  value (js/Object.)]
              (do (vs.core/aset value ":pass" 0)
                  (vs.core/aset value ":fail" 0)
                  (set! (.-value results) value)
                  (set! (.-watches results) (js/Object.))
                  (vs.core/aset $ns "*test-results*" results)
                  (vs.core/aset runtime "$STAR$test_results$STAR$" results)
                  (vs.core/aset runtime "report_pass$BANG$"
                        (fn [] (vs.core/aset (.-value results) ":pass"
                                     (+ (vs.core/aget (.-value results) ":pass") 1))))
                  (vs.core/aset runtime "report_fail$BANG$"
                        (fn [msg]
                          (do (vs.core/aset (.-value results) ":fail"
                                    (+ (vs.core/aget (.-value results) ":fail") 1))
                              (if (js/Boolean msg) (.log js/console msg))
                              nil)))
                  (vs.core/aset $ns "report-pass!" (vs.core/aget runtime "report_pass$BANG$"))
                  (vs.core/aset $ns "report-fail!" (vs.core/aget runtime "report_fail$BANG$"))))))))

;; clojure.string — the loader's minimal browser shim (older than the
;; ported clojure.string builtins; builtin-first still wins for this
;; ns — a recorded browser divergence). split-lines is regex-free:
;; split on \n, trim one trailing \r per line.
(defn- -bl-split-lines [s]
  (.map (.split s "\n")
        (fn [line]
          (if (.endsWith line "\r") (.slice line 0 -1) line))))
(defn- -bl-clojure-string-row [runtime]
  (let [$ns (.-$ns runtime)]
    (do (vs.core/aset $ns "clojure.string/split" (fn [s re] (.split s re)))
        (vs.core/aset $ns "clojure.string/join" (fn [sep coll] (.join (js/Array.from coll) sep)))
        (vs.core/aset $ns "clojure.string/trim" (fn [s] (.trim s)))
        (vs.core/aset $ns "clojure.string/lower-case" (fn [s] (.toLowerCase s)))
        (vs.core/aset $ns "clojure.string/upper-case" (fn [s] (.toUpperCase s)))
        (vs.core/aset $ns "clojure.string/starts-with?" (fn [s prefix] (.startsWith s prefix)))
        (vs.core/aset $ns "clojure.string/ends-with?" (fn [s suffix] (.endsWith s suffix)))
        (vs.core/aset $ns "clojure.string/includes?" (fn [s sub] (.includes s sub)))
        (vs.core/aset $ns "clojure.string/replace" (fn [s match replacement] (.replace s match replacement)))
        (vs.core/aset $ns "clojure.string/split-lines" -bl-split-lines)
        (vs.core/aset $ns "clojure.string/index-of"
              (fn [s sub] (let [i (.indexOf s sub)] (if (>= i 0) i nil))))
        (vs.core/aset $ns "clojure.string/blank?"
              (fn [s] (if (js/Boolean s) (js/Object.is (.-length (.trim s)) 0) true)))
        nil)))

(defn- -bl-builtins []
  (let [b (js/Object.)]
    (do (vs.core/aset b "vs.replicant" -bl-replicant-row)
        (vs.core/aset b "vs.nexus" (fn [rt] (nexus-register-js rt)))
        (vs.core/aset b "clojure.test" -bl-clojure-test-row)
        (vs.core/aset b "clojure.string" -bl-clojure-string-row)
        b)))

;; ── dependency extraction (the ns-form aliases/refers scan) ──────

(defn- -bl-extract-deps [source]
  ;; The JS original's isList/isSym head-guard was stale against the
  ;; form rep (measured: deps silently [] — ab.b never loaded for an
  ;; (ns ab.a (:require [ab.b :as b])) chain), so it is not carried.
  ;; Instead parseNsForm self-validates — a non-ns head THROWS to the
  ;; swallow — and the read runs slab-forms OFF (with them ON a giant
  ;; source slab-marshals and throws, shipping deps=[] silently; also
  ;; measured).
  (let [clj (js/Array.)
        CH (ch-surface-js)]
    (do (try
          (let [sfWas (vs.form-runtime/slabFormsActive)
                forms (try
                        (let [ropts (js/Object.)]
                          (do (vs.form-runtime/setSlabFormsEnabled false)
                              (set! (.-readCond ropts) "allow")
                              (set! (.-features ropts)
                                    (js/Set. (js/Array. "val" "cljs" "default")))
                              (.readStringAll CH source ropts)))
                        (finally (vs.form-runtime/setSlabFormsEnabled sfWas)))]
            (if (js/Object.is (.-length forms) 0)
              nil
              (let [ctx (.parseNsForm CH (vs.core/aget forms 0))
                    aliases (js/Object.values (.aliasesAll ctx))
                    refers (js/Object.values (.refersAll ctx))
                    an (.-length aliases)
                    rn (.-length refers)]
                (do (loop [i 0]
                      (if (< i an)
                        (do (let [nsv (vs.core/aget aliases i)]
                              (if (if (-bl-str? nsv)
                                    (if (js/Boolean nsv)
                                      (if (js/Object.is nsv "clojure.core")
                                        false
                                        (not (.includes clj nsv)))
                                      false)
                                    false)
                                (.push clj nsv)))
                            (recur (+ i 1)))))
                    (loop [i 0]
                      (if (< i rn)
                        (do (let [qualName (vs.core/aget refers i)]
                              (if (if (-bl-str? qualName) (js/Boolean qualName) false)
                                (let [nsv (if (.includes qualName "/")
                                            (vs.core/aget (.split qualName "/") 0)
                                            qualName)]
                                  (if (if (js/Boolean nsv) (not (.includes clj nsv)) false)
                                    (.push clj nsv)))))
                            (recur (+ i 1)))))))))
          (catch :default _e nil))
        clj)))

;; ── path resolution ──────────────────────────────────────────────

(defn- -bl-resolve-ns-path [S nsName]
  (let [relativePath (.join (.split (.join (.split nsName ".") "/") "-") "_")
        extensions (js/Array. ".vs" ".clj" ".cljc" ".cljs")
        candidates (js/Array.)
        basePaths (.-basePaths S)
        bn (.-length basePaths)
        en (.-length extensions)]
    (do (loop [b 0]
          (if (< b bn)
            (do (loop [e 0]
                  (if (< e en)
                    (do (.push candidates
                               (str (vs.core/aget basePaths b) "/" relativePath (vs.core/aget extensions e)))
                        (recur (+ e 1)))))
                (recur (+ b 1)))))
        ;; Ported .vs stdlib (and vs.net): vs.<name> -> <base>/vs/stdlib/…;
        ;; vs.net.<name> also -> <base>/vs/… (replaces their BUILTINS rows).
        (if (.startsWith nsName "vs.")
          (loop [b 0]
            (if (< b bn)
              (do (.push candidates
                         (str (vs.core/aget basePaths b) "/vs/stdlib/" (.slice relativePath 3) ".vs"))
                  (if (.startsWith nsName "vs.net.")
                    (.push candidates
                           (str (vs.core/aget basePaths b) "/vs/" (.slice relativePath 3) ".vs")))
                  (recur (+ b 1))))))
        ;; Ported builtin vocab -> <base>/vs/builtins/<name>.vs.
        (let [vocab (js/Object.)]
          (do (vs.core/aset vocab "clojure.string" "string")
              (vs.core/aset vocab "clojure.walk" "walk")
              (vs.core/aset vocab "clojure.set" "set")
              (vs.core/aset vocab "clojure.pprint" "pprint")
              (vs.core/aset vocab "valuescript.inspect" "inspect")
              (let [v (vs.core/aget vocab nsName)]
                (if (js/Boolean v)
                  (loop [b 0]
                    (if (< b bn)
                      (do (.push candidates
                                 (str (vs.core/aget basePaths b) "/vs/builtins/" v ".vs"))
                          (recur (+ b 1)))))))))
        candidates)))

;; findAndRead — walk the candidates, awaiting readFile per step; a
;; throw or a nullish read falls through to the next candidate.
(defn- -bl-far-step [S candidates nsName i]
  (if (>= i (.-length candidates))
    (js/Promise.resolve nil)
    (let [path (vs.core/aget candidates i)
          p (try (js/Promise.resolve ((.-readFile S) path))
              (catch :default _e (js/Promise.resolve nil)))]
      (.then p
             (fn [source]
               (if (nil? source)
                 (-bl-far-step S candidates nsName (+ i 1))
                 (let [r (js/Object.)]
                   (do (set! (.-path r) path)
                       (set! (.-source r) source)
                       r))))
             (fn [_e] (-bl-far-step S candidates nsName (+ i 1)))))))

(defn- -bl-find-and-read [S nsName]
  (if (-bl-fn? (.-readFile S))
    (-bl-far-step S (-bl-resolve-ns-path S nsName) nsName 0)
    (js/Promise.resolve nil)))

;; ── alias copy (realNs -> nsName rows on $ns) ────────────────────

(defn- -bl-alias-copy [runtime realNs nsName]
  (if (if (js/Boolean realNs)
        (if (js/Object.is realNs nsName) false (js/Boolean (.-$ns runtime)))
        false)
    (let [$ns (.-$ns runtime)
          prefix (str realNs "/")
          targetPrefix (str nsName "/")
          ks (js/Object.keys $ns)
          n (.-length ks)]
      (loop [i 0]
        (if (< i n)
          (do (let [key (vs.core/aget ks i)]
                (if (.startsWith key prefix)
                  (vs.core/aset $ns (str targetPrefix (.slice key (.-length prefix)))
                        (vs.core/aget $ns key))))
              (recur (+ i 1))))))))

;; ── require — sequential deps as an index-carrying step chain ────

(defn- -bl-deps-step [S deps runtime i]
  (if (>= i (.-length deps))
    (js/Promise.resolve nil)
    (.then (-bl-require S (vs.core/aget deps i) runtime)
           (fn [_r] (-bl-deps-step S deps runtime (+ i 1))))))

;; the precompiled fast path: walk .vs candidates through
;; importPrecompiled; on a module with install(), load deps then install.
(defn- -bl-pre-step [S candidates nsName runtime i]
  (if (>= i (.-length candidates))
    (js/Promise.resolve nil)
    (let [path (vs.core/aget candidates i)]
      (if (not (.endsWith path ".vs"))
        (-bl-pre-step S candidates nsName runtime (+ i 1))
        (let [p (try (js/Promise.resolve ((.-importPrecompiled S) path))
                  (catch :default _e (js/Promise.resolve nil)))]
          (.then p
                 (fn [mod]
                   (if (if (js/Boolean mod) (-bl-fn? (.-install mod)) false)
                     (do (if (js/Boolean (.-onNs S)) ((.-onNs S) nsName "precompiled"))
                         (let [depsList (if (js/Array.isArray (.-deps mod)) (.-deps mod) (js/Array.))]
                           (.then (-bl-deps-step S depsList runtime 0)
                                  (fn [_d]
                                    (.then (js/Promise.resolve
                                             (.install mod runtime (.-$ns runtime)))
                                           (fn [_i]
                                             (let [realNs (if (js/Boolean (.-ns mod)) (.-ns mod) nsName)]
                                               (do (-bl-alias-copy runtime realNs nsName)
                                                   (let [result (js/Object.)]
                                                     (do (set! (.-ns result) nsName)
                                                         (set! (.-realNs result) realNs)
                                                         (set! (.-path result) path)
                                                         (set! (.-precompiled result) true)
                                                         (.set (.-loaded S) nsName result)
                                                         (if (if (js/Boolean realNs)
                                                               (not (js/Object.is realNs nsName))
                                                               false)
                                                           (.set (.-loaded S) realNs result))
                                                         result))))))))))
                     (-bl-pre-step S candidates nsName runtime (+ i 1))))
                 (fn [_e] (-bl-pre-step S candidates nsName runtime (+ i 1)))))))))

;; the source path: find + read, compile, deps, jit-eval, alias, record.
(defn- -bl-source-path [S nsName runtime]
  (.then (-bl-find-and-read S nsName)
         (fn [found]
           (if (nil? found)
             (throw (js/Error. (str "Namespace not found: " nsName
                                    "\nSearched: "
                                    (.join (-bl-resolve-ns-path S nsName) ", "))))
             (do (if (js/Boolean (.-onNs S)) ((.-onNs S) nsName "source"))
                 (let [CH (ch-surface-js)
                       compiled (.compileNamespace CH (.-source found))
                       realNs (.-ns compiled)
                       deps (if (> (.-length (.-forms compiled)) 0)
                              (-bl-extract-deps (.-source found))
                              (js/Array.))]
                   (.then (-bl-deps-step S deps runtime 0)
                          (fn [_d]
                            (let [eopts (js/Object.)]
                              (do (set! (.-sourceFile eopts) (.-sourceFile compiled))
                                  (set! (.-source eopts) (.-source compiled))
                                  (.then (js/Promise.resolve
                                           (vs.jit-host/jitEvalProgram (.-forms compiled) runtime eopts))
                                         (fn [_e]
                                           (do (-bl-alias-copy runtime realNs nsName)
                                               (let [result (js/Object.)]
                                                 (do (set! (.-compiled result) compiled)
                                                     (set! (.-ns result) nsName)
                                                     (set! (.-realNs result) realNs)
                                                     (set! (.-path result) (.-path found))
                                                     (.set (.-loaded S) nsName result)
                                                     (if (if (js/Boolean realNs)
                                                           (not (js/Object.is realNs nsName))
                                                           false)
                                                       (.set (.-loaded S) realNs result))
                                                     result)))))))))))))))

(defn- -bl-require [S nsName runtime]
  (if (.has (.-loaded S) nsName)
    (js/Promise.resolve (.get (.-loaded S) nsName))
    ;; builtins: extra (app-supplied) rows win over the core map. Names
    ;; may arrive with a leading control char (the keyword-prefix rep) —
    ;; strip it for the lookup, exactly as the JS did.
    (let [cleanName (if (< (.charCodeAt nsName 0) 32) (.slice nsName 1) nsName)
          extra (.-extraBuiltins S)
          builtins (.-builtins S)
          regClean (let [x (vs.core/aget extra cleanName)] (if (nil? x) (vs.core/aget builtins cleanName) x))
          reg (if (nil? regClean)
                (let [x (vs.core/aget extra nsName)] (if (nil? x) (vs.core/aget builtins nsName) x))
                regClean)]
      (if (not (nil? reg))
        (let [req (fn [n rt] (-bl-require S n rt))]
          (.then (js/Promise.resolve (reg runtime req))
                 (fn [_r]
                   (let [cleanHit (if (nil? (vs.core/aget extra cleanName))
                                    (not (nil? (vs.core/aget builtins cleanName)))
                                    true)
                         realName (if cleanHit cleanName nsName)
                         result (js/Object.)]
                     (do (set! (.-ns result) realName)
                         (set! (.-builtin result) true)
                         (.set (.-loaded S) nsName result)
                         (if (not (js/Object.is realName nsName))
                           (.set (.-loaded S) realName result))
                         result)))))
        (if (.has (.-loading S) nsName)
          (throw (js/Error. (str "Circular dependency: " nsName)))
          (do (.add (.-loading S) nsName)
              (.finally
                (if (-bl-fn? (.-importPrecompiled S))
                  (.then (-bl-pre-step S (-bl-resolve-ns-path S nsName) nsName runtime 0)
                         (fn [pre]
                           (if (nil? pre)
                             (-bl-source-path S nsName runtime)
                             pre)))
                  (-bl-source-path S nsName runtime))
                (fn [] (.delete (.-loading S) nsName)))))))))

;; ── the loader factory (the public surface) ──────────────────────

(defn createBrowserLoader [opts]
  (let [o (if (-bl-undef? opts) (js/Object.) opts)
        S (js/Object.)]
    (do (set! (.-basePaths S) (if (js/Boolean (.-basePaths o)) (.-basePaths o) (js/Array. ".")))
        (set! (.-readFile S) (.-readFile o))
        (set! (.-extraBuiltins S) (if (js/Boolean (.-extraBuiltins o)) (.-extraBuiltins o) (js/Object.)))
        (set! (.-importPrecompiled S) (if (js/Boolean (.-importPrecompiled o)) (.-importPrecompiled o) nil))
        (set! (.-onNs S) (if (-bl-fn? (.-onNs o)) (.-onNs o) nil))
        (set! (.-loaded S) (js/Map.))
        (set! (.-loading S) (js/Set.))
        (set! (.-builtins S) (-bl-builtins))
        (let [loader (js/Object.)]
          (do (set! (.-require loader) (fn [nsName runtime] (-bl-require S nsName runtime)))
              (set! (.-loadedNamespaces loader)
                    (fn [] (js/Array.from (.keys (.-loaded S)))))
              loader)))))
