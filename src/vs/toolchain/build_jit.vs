(ns vs.toolchain.build-jit
  "vs.toolchain.build-jit — Wave 7 PREP (close-out item 12; IMPL-PLAN §3.7, §5 W7-B): the JIT cache and the
   JVM runner's execution path for a vs_wasm_jar.

   JIT CACHE (§3.7). Key = (module digest, runtime+version, target platform, grant shape) → native artifact,
   stored in the tier-2 basis cache layout (vs.toolchain.build-cas). The key is a §3.3 action key
   (bk/action-key), so the manifest machinery, the action log and the corruption refusals are build-cas's own:
     {:rule :vs-jit/1 :tool {:id <runtime id> :digest <runtime+version digest>}
      :cmd [\"jit\" \"--platform\" <platform>] :env {} :inputs [<module digest>]
      :sister :jvm :unit :ns :grant <grant shape, sorted vector>}
   Grant shape is IN the key (many-body §10.5: omitting it is the known bug shape) — a different grant over the
   same module is a different artifact.

   RUNNER (§3.7 'Runners'). run-jar reads the jar with 1brc's reader (vs.toolchain.build-jar: jar-entries,
   jar-caps — the META-INF/vs/caps.edn shape is consumed, never rebuilt), picks one leg's wasm, computes the
   grant as manifest world ∩ local policy, looks the key up in the cache (hit: the stored artifact; miss: the
   runtime's :jit, then publish), and instantiates + executes through the runtime's :execute. An artifact whose
   proven imports are not inside the grant is refused at instantiation, naming the capability.

   RUNTIME SEAM. A runtime is {:id :version :jit (fn [module-bytes grant] artifact-bytes)
   :execute (fn [artifact grant input] output)}. stand-in-runtime is a pure .vs runtime (its 'native artifact'
   is the module's proven import table, canonical EDN); the endive-on-JVM JIT plugs in through the same seam.
   PREP: no endive build is on this box and no JIT-vs-interpreter bench is claimed (W7-B's evidence rule)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-proof :as proof]))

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

(defn run-jar
  "run one leg of jar bytes j through the JIT cache. opts {:runtime :platform :tier :policy :leg :input}.
   → {:label :leg :key :module-digest :grant :cache :hit|:miss :output}"
  [j opts]
  (let [rt (:runtime opts)
        t  (:tier opts)
        pf (or (:platform opts) "jvm-21")
        l  (jar-leg j (:leg opts))
        md (bk/bytes-digest (:module l))
        g  (grant-shape (:world l) (:policy opts))
        a  (jit-action md rt pf g)
        k  (bk/action-key a)
        hit (lookup t k)
        art (or hit
                (let [b ((:jit rt) (:module l) g)]
                  (cas/record-action! t a 0 nil {"artifact" b})
                  b))
        out ((:execute rt) art g (:input opts))]
    {:label (:label l) :leg (:leg l) :key k :module-digest md :grant g
     :cache (if hit :hit :miss) :output out}))

;; ── the stand-in runtime (pure .vs; the endive-on-JVM runtime plugs in through the same seam) ───────────

(defn stand-in-runtime
  "a pure .vs runtime. :jit lowers the module to its proven import table (prove-module!, unknown import refused);
   :execute instantiates against the grant — an import outside the grant is refused naming the capability — and
   answers a deterministic transcript. jit-count (an atom, optional) counts :jit calls."
  ([] (stand-in-runtime nil))
  ([jit-count]
   {:id "vs-stand-in" :version "1"
    :jit (fn [module grant]
           (when jit-count (swap! jit-count inc))
           (let [p (proof/prove-module! module)]
             (bk/canonical-edn {:kind "stand-in-native"
                                :module (bk/bytes-digest module)
                                :imports (mapv (fn [r] [(:module r) (:name r) (vec (sort (:caps r)))]) (:imports p))
                                :caps (vec (sort (:proven p)))})))
    :execute (fn [artifact grant input]
               (let [a    (cas/read-canonical artifact)
                     gs   (set grant)
                     over (first (remove gs (:caps a)))]
                 (when over
                   (fail :build-jit/outside-grant
                         (str "instantiation refused: module needs " over ", grant has " (pr-str grant))
                         {:capability over :grant grant}))
                 (str "module " (:module a) "\n"
                      (str/join "" (map (fn [i] (str "import " (nth i 0) " " (nth i 1) "\n")) (:imports a)))
                      "input " (pr-str input) "\n")))}))
