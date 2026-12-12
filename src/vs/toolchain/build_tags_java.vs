(ns vs.toolchain.build-tags-java
  "vs.toolchain.build-tags-java — the Java Layer-1 tagger and the TeaVM shim index (Bazel build-out IMPL-PLAN §3.6,
   lane W4-A). Two steps, both pure over data:

   · shim-index: a built TeaVM module's FUNCTION imports (the calls that cross to the host shim; only crossing calls
     are indexed) → {:shim-index/version 1 :label :sister :teavm :crossing [{:import \"module/name\" :api <JDK API>}]
     :unattributed [\"module/name\" …]}, each import attributed to the JDK surface it serves through the table's
     :teavm/imports. The index is the teavm_library rule's named output, checked in with the artifact, and ships in
     the Wave-7 jar (§3.7).
   · infer: a shim index → {:caps {:teavm #{registry names}} :by-api {api #{caps}} :findings [...]}, through the
     table's :api. A crossing API the table does not know is a TABLE GAP — a finding naming the API, never a silent
     empty tag; an import the table cannot attribute is a finding too; a :findings API (process spawn) is always a
     finding.

   The table is data: src/vs/toolchain/build_tags_java.edn, versioned with the rules (read-table validates it: every
   capability a vs.cap/capabilities key). check-index answers gate (b) both directions (index vs the module's own
   imports); check-superset answers gate (c) (inferred ⊇ Layer-2 proven; proven ⊄ inferred is W4-D's drift failure).

   Solution code: no host interop; the wasm reader and the registry are the only inputs."
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.wasm :as wasm]))

(def table-path "src/vs/toolchain/build_tags_java.edn")

(defn- refuse [msg data] (throw (ex-info msg data)))

(defn read-table
  "the table's EDN text -> the table, validated: :build-tags/version 1, :sister :teavm, and every capability in :api
   a key of vs.cap/capabilities (an unknown name refuses, naming it and its API)"
  [text]
  (let [t (read-string text)]
    (when-not (and (map? t) (= 1 (:build-tags/version t)) (= :teavm (:sister t)))
      (refuse "build_tags_java: not a v1 :teavm table" {:build-tags/error :bad-table}))
    (doseq [e (:api t)]
      (doseq [c (val e)]
        (when-not (contains? cap/capabilities c)
          (refuse (str "build_tags_java: " (key e) " names " c ", not a registry capability")
                  {:build-tags/error :unknown-capability :api (key e) :capability c}))))
    t))

(defn module-imports
  "the bytes of a built module -> the sorted vector of its function imports as \"module/name\" (kind 0 only: a
   memory or table import is not a call)"
  [b]
  (let [m (wasm/parse-imports b) s (:bytes m)]
    (vec (sort (distinct
                (for [imp (:imports m) :when (= 0 (:kind imp))]
                  (str (vs.core/byte-subs s (first (:module imp)) (second (:module imp))) "/"
                       (vs.core/byte-subs s (first (:name imp)) (second (:name imp))))))))))

(defn- split-import
  "\"module/name\" -> [module name] at the LAST slash (a component module name carries its own: wasi:io/streams)"
  [mn]
  (let [n (count mn)
        i (loop [j (- n 1)] (cond (< j 0) -1 (= "/" (subs mn j (+ j 1))) j :else (recur (- j 1))))]
    (if (< i 0) [mn ""] [(subs mn 0 i) (subs mn (+ i 1))])))

(defn attribute
  "one \"module/name\" import -> the JDK API the table attributes it to, or nil"
  [table mn]
  (let [[m n] (split-import mn) im (:teavm/imports table)]
    (get im [m n] (get im [m "*"]))))

(defn shim-index
  "label, the module's function imports (module-imports) and the table -> the shim index (canonical-renderable)"
  [label imports table]
  (let [rows (mapv (fn [mn] {:import mn :api (attribute table mn)}) (sort imports))]
    {:shim-index/version 1
     :label label
     :sister :teavm
     :crossing (filterv (fn [r] (some? (:api r))) rows)
     :unattributed (mapv :import (filterv (fn [r] (nil? (:api r))) rows))}))

(defn- api-class [api]
  (let [i (str/index-of api "#")] (if (nil? i) api (subs api 0 i))))

(defn api-caps
  "one JDK API -> [:caps #{…}] | [:finding reason] | [:gap]: exact entry first, then its class"
  [table api]
  (let [f (:findings table) a (:api table) c (api-class api)]
    (cond
      (contains? f api) [:finding (get f api)]
      (contains? f c) [:finding (get f c)]
      (contains? a api) [:caps (get a api)]
      (contains? a c) [:caps (get a c)]
      :else [:gap])))

(defn infer
  "a shim index and the table -> {:caps {:teavm #{…}} :by-api {api #{…}} :findings [{:finding kw …}]} — the
   target's inferred set for the TeaVM leg, in the §3.1 per-sister budget-map shape"
  [index table]
  (let [apis (vec (sort (distinct (map :api (:crossing index)))))
        res (mapv (fn [api] [api (api-caps table api)]) apis)
        by-api (into (sorted-map) (for [[api [k v]] res :when (= k :caps)] [api v]))
        findings (vec (concat
                       (for [mn (:unattributed index)] {:finding :unattributed-import :import mn})
                       (for [[api [k v]] res :when (= k :gap)] {:finding :table-gap :api api})
                       (for [[api [k v]] res :when (= k :finding)] {:finding :no-capability :api api :reason v})))]
    {:caps {:teavm (into #{} (mapcat val by-api))}
     :by-api by-api
     :findings findings}))

(defn check-index
  "gate (b): the index against the module's own function imports, both directions -> {:missing [imports in the
   module the index lacks] :extra [index rows the module does not import] :exact? bool}"
  [index imports]
  (let [have (set (concat (map :import (:crossing index)) (:unattributed index)))
        want (set imports)
        missing (vec (sort (remove have want)))
        extra (vec (sort (remove want have)))]
    {:missing missing :extra extra :exact? (and (empty? missing) (empty? extra))}))

(defn check-superset
  "gate (c): inferred ⊇ proven? -> {:ok? bool :missing #{proven caps the tagger did not infer} :headroom #{inferred
   caps the module does not prove}} (headroom is budget, not an error, §3.6)"
  [inferred proven]
  (let [i (set inferred) p (set proven)]
    {:ok? (every? i p)
     :missing (into #{} (remove i p))
     :headroom (into #{} (remove p i))}))

(defn render
  "canonical EDN text of a shim index or an inference (byte-stable: build-keys' canonical printer) + newline"
  [x]
  (str (bk/canonical-edn x) "\n"))
