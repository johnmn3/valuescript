(ns vs.toolchain.build-jit
  "vs.toolchain.build-jit — Wave 7 PREP (close-out item 12; IMPL-PLAN §3.7, §5 W7-B): the JIT cache contract that
   the JVM runner on endive (src/hosts/jvm/src/vs/host/endive_jit.clj, vs.host.endive-jit) writes and this tree reads.

   KEY (§3.7). (module digest, runtime+version, target platform, grant shape) → native artifact, stored in the tier-2
   basis cache layout (vs.toolchain.build-cas). The key is the §3.3 action key (bk/action-key) of
     {:rule :vs-jit/1 :tool {:id \"endive\" :digest <digest of (endive-runtime): {:id \"endive\" :version <endive-patch/VERSION>}>}
      :cmd [\"jit\" \"--platform\" <platform>] :env {} :inputs [<module digest>]
      :sister :jvm :unit :ns :grant <grant shape: manifest world ∩ local policy, sorted>}
   Grant shape is IN the key (many-body §10.5). The JVM runner computes the same key with its own port of
   canonical EDN; the test asserts the two agree on the miniature jar.

   RUNTIME. endive (run.endive, the Chicory successor) 1.2.0, its compiler our build (src/hosts/jvm/endive-patch) — the compiler
   (run.endive.compiler.MachineFactoryCompiler) JIT-compiles the module to JVM bytecode on first use and takes a
   run.endive.compiler.Cache; the runner's Cache stores the compiled machine under the key above. This namespace
   does not run wasm; it holds the key, the jar/leg reading over 1brc's vs.toolchain.build-jar (META-INF/vs/caps.edn
   consumed, never rebuilt), the grant check, and the cache lookup."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-proof :as proof]))

(def endive-version-file
  "our endive build's version, its one source: vs.host.endive-patch stamps it into the compiler jar's manifest and
   the JVM runner reads it back from the jar it loaded (vs.host.endive-jit/runtime)"
  "src/hosts/jvm/endive-patch/VERSION")

(defn endive-runtime
  "the runtime the JVM runner uses (src/hosts/jvm deps.edn :endive-jit): endive at our build's version, read from
   endive-version-file (tried at the root preopen, then relative)"
  []
  (let [f endive-version-file
        v (or (cas/read-file (str "/" f)) (cas/read-file f))]
    (when-not v (throw (ex-info (str "build-jit: no " f) {:type :build-jit/no-endive-version :file f})))
    {:id "endive" :version (str/trim v)}))

(defn- fail [type msg data]
  (throw (ex-info msg (assoc data :type type))))

(defn grant-shape
  "manifest world ∩ local policy, as a sorted vector (canonical; the key's :grant). policy nil = no local narrowing."
  [world policy]
  (vec (sort (if (nil? policy) (set world) (filter (set policy) world)))))

(defn runtime-digest
  "the digest naming a runtime + version (the key's :tool :digest)"
  [runtime]
  (bk/canonical-digest {:id (str (:id runtime)) :version (str (:version runtime))}))

(defn jit-action
  "the §3.3 action whose key is the JIT cache key for module digest md under runtime, platform and grant"
  [md runtime platform grant]
  {:rule :vs-jit/1
   :tool {:id (str (:id runtime)) :digest (runtime-digest runtime)}
   :cmd ["jit" "--platform" (str platform)]
   :env {}
   :inputs [md]
   :sister :jvm
   :unit :ns
   :grant grant})

(defn jit-key
  "the JIT cache key (§3.7): (module digest, runtime+version, target platform, grant shape)"
  [md runtime platform grant]
  (bk/action-key (jit-action md runtime platform grant)))

(defn jar-leg
  "{:label :ns :leg :module :world} for one leg of jar bytes j, from its META-INF/vs/caps.edn. leg nil = the jar's
   only leg. Hard errors: :build-jit/no-leg, :build-jit/ambiguous-leg, :build-jit/missing-module."
  [j leg]
  (let [ents (jar/jar-entries j)
        caps (jar/jar-caps j)
        legs (vec (sort (keys (:caps caps))))
        leg  (or leg (if (= 1 (count legs))
                       (first legs)
                       (fail :build-jit/ambiguous-leg (str "jar " (:label caps) " has legs " (pr-str legs) "; name one")
                             {:legs legs})))
        nsn  (first (sort (keys (:namespaces caps))))]
    (when-not (contains? (:caps caps) leg)
      (fail :build-jit/no-leg (str "jar " (:label caps) " has no leg " leg " in META-INF/vs/caps.edn")
            {:label (:label caps) :leg leg}))
    (let [nm (jar/leg-entry-name leg nsn)
          m  (get ents nm)]
      (when (nil? m)
        (fail :build-jit/missing-module (str "jar " (:label caps) " has no entry " nm) {:entry nm}))
      {:label (:label caps) :ns nsn :leg leg :module m :world (get (:caps caps) leg)})))

(defn lookup
  "the cached artifact bytes for key k in tier t, or nil on a miss"
  [t k]
  (let [m (cas/get-manifest t k)]
    (when m
      (let [d (get-in m [:outputs "artifact" :digest])]
        (when d (cas/get-blob t d))))))


(defn import-capability
  "the registry capability an import's module names: \"wasi:io/streams@0.2.0\" → \"wasi:io/streams\" (the runner's rule)"
  [module]
  (let [i (str/index-of module "@")] (if (nil? i) module (subs module 0 i))))

(defn check-grant
  "the instantiation check the runner applies: every import's capability must be in grant. nil when it is; else
   {:capability c :message s}, c the first ungranted capability in import order"
  [label leg module grant]
  (let [gs   (set grant)
        caps (map (fn [r] (import-capability (:module r))) (:imports (proof/prove-module module)))
        over (first (remove gs caps))]
    (when over
      {:capability over
       :message (str "instantiation refused: " label " leg " leg " imports " over ", grant has " (pr-str (vec grant)))})))
