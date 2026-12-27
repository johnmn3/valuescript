(ns vs.toolchain.invs-endive
  "The in-VS execution point of 'one jar, three execution points' (IMPL-PLAN §3.7), routed to endive's JIT on the JVM.
   A VS program opens a vs_wasm_jar (vs.toolchain.build-jar's reader: META-INF/vs/caps.edn + <sister>/<ns>.<sister>.leg),
   decides admission itself — the leg's Layer-2 reach (vs.toolchain.build-proof/prove-module!, one row an import) must
   sit inside the caps.edn grant for that leg; else it refuses naming the first capability outside it — writes the
   leg's capability map on file (<cache>/<leg sha256>.capmap.edn, the shape vs.host.endive-point enforces from), then
   hands the jar and the leg to the host over the vs.host bridge:

     [endive run <jar> <leg> <capmap> <cache>]   (paths as this program sees them)

   served by the JVM host (src/hosts/jvm: clojure -M:run-endive --serve endive …), which runs the leg on endive 1.2.0's JIT
   with endive's own WASI (vs.host.endive-point/run-point: its grant check against the map, its tier-2 JIT cache) and
   answers {exit stdout stderr cache machine module_digest key}. No wasm is executed in-guest: the engine is endive.
   A host that does not serve the endive family refuses at request! (`no host serves op family :endive`)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [java.io.File :as jf]
            [vs.host :as host]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.sha256 :as sha]))

(defn- fail [type msg data]
  (throw (ex-info msg (assoc data :type type))))

(defn read-bytes
  "a file's bytes (a byte string), or a refusal naming the path"
  [p]
  (let [r (wasi/path-read p)]
    (if (number? r) (fail :invs-endive/no-file (str "cannot read " p " (errno " r ")") {:path p}) r)))

(defn capability-map
  "the leg's capability map on file: {:leg-sha256 :label :leg :imports [[module name [capability …sorted]] …]} —
   exactly prove-module's rows, in section order"
  [label leg digest rows]
  {:leg-sha256 digest
   :label label
   :leg leg
   :imports (mapv (fn [r] [(:module r) (:name r) (vec (sort (:caps r)))]) rows)})

(defn admit
  "jar bytes, leg keyword -> {:label :leg :digest :grant :reach :capmap}. Refuses a jar without the leg, and a leg whose
   reach leaves the caps.edn grant (ex-data :capability the first such, :extras {cap [module/name …]})"
  [jar-bytes leg]
  (let [ents (jar/jar-entries jar-bytes)
        manifest (jar/jar-caps jar-bytes)
        label (:label manifest)
        nsn (first (sort (keys (:namespaces manifest))))
        entry (jar/leg-entry-name leg nsn)
        bs (get ents entry)]
    (when (nil? bs)
      (fail :invs-endive/no-leg (str "instantiation refused: " label " jar carries no " entry)
            {:label label :leg leg :entries (vec (sort (keys ents)))}))
    (let [digest (sha/hex bs)
          grant (or (get (:caps manifest) leg) #{})
          pm (proof/prove-module! bs)
          rows (:imports pm)
          outside (vec (sort (remove (fn [c] (contains? grant c)) (:proven pm))))]
      (when (seq outside)
        (let [extras (reduce (fn [a r]
                               (reduce (fn [a2 c]
                                         (if (contains? grant c) a2
                                             (assoc a2 c (conj (or (get a2 c) []) (str (:module r) "/" (:name r))))))
                                       a (:caps r)))
                             {} rows)]
          (fail :invs-endive/refused
                (str "instantiation refused: " label " leg " leg " (sha256 " digest ") needs " (first outside)
                     " — not in META-INF/vs/caps.edn grant (extras " (pr-str extras) ")")
                {:capability (first outside) :extras extras :digest digest})))
      {:label label :leg leg :digest digest :grant grant :reach (:proven pm)
       :capmap (capability-map label leg digest rows)})))

(defn run-jar!
  "the jar's leg at the in-VS point: admit, write the capability map under `cache`, then [endive run …] on the host ->
   {:label :leg :digest :exit :stdout :stderr :cache :machine :key}. Throws the host's refusal or failure."
  [jar-path leg cache]
  (let [a (admit (read-bytes jar-path) leg)
        capmap-path (str cache "/" (:digest a) ".capmap.edn")]
    (jf/-hmkdir cache)
    (let [e (wasi/path-write capmap-path (str (model/render-edn (:capmap a)) "\n") 0)]
      (when-not (= e 0) (fail :invs-endive/write (str "cannot write " capmap-path " (errno " e ")") {:path capmap-path})))
    (let [v (host/value! [:endive :run jar-path (name leg) capmap-path cache])]
      {:label (:label a) :leg leg :digest (:digest a)
       :exit (get v "exit") :stdout (get v "stdout") :stderr (get v "stderr")
       :cache (get v "cache") :machine (get v "machine") :key (get v "key")})))
