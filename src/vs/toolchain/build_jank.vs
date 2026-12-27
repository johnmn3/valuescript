(ns vs.toolchain.build-jank
  "vs.toolchain.build-jank — the jank leg's capability guarantee (Bazel build-out IMPL-PLAN §3.6; lane W4-C).

   Jank has NO Layer-1 tagger: a jank target's capabilities are DECLARED in bazel.vs.edn (§3.1 :caps, the
   per-sister budget map's :jank entry, validated against the frozen registry by vs.toolchain.build-model), and
   the guarantee is Layer-2 proof only — vs.toolchain.build-proof over the built wasm module. The proven set is
   what ships (lockfile :caps, §3.2). Nothing here computes an inferred set: every result carries :inferred nil
   and :tagger :none, and W4-D's drift comparison for this leg runs against :declared in place of an inferred set.

   The comparison (the drift rule's shape with declared standing in for inferred):
     proven ⊆ declared  → ok; declared − proven is :headroom (reported, not an error)
     proven ⊄ declared  → FAILURE naming each undeclared capability and the import(s) that proved it:
                          ex-info :build-jank/undeclared-capability {:over [{:capability c :imports [\"m/n\" …]}]}
   An unknown import is build-proof's own refusal (prove-module!), surfaced unchanged.

   MEASURED (W4-C, at base 9f2bdd2a26): build_proof exposes prove-module / prove-module! and the tables, and
   no drift/declared comparison — this namespace composes the comparison over prove-module's rows (each row
   names its module/name and the caps it proves), so the failure can name the import. W4-D owns the drift
   rule wired into packaging."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-model :as bm]
            [vs.toolchain.build-proof :as proof]))

(def leg :jank)

(defn- fail [type msg data] (throw (ex-info (str "build-jank: " msg) (assoc data :type type))))

(defn declared-caps
  "The :jank declared set of the target labelled label in the parsed bazel.vs.edn config. The config is
   validated by build-model first (so every declared name is a registry name — :build-model/unknown-capability
   otherwise). A target with no :jank declaration throws :build-jank/no-declared-caps: the leg has no tagger
   to fall back on, so an undeclared jank target cannot build."
  [config label]
  (bm/validate config)
  (let [t (first (filter (fn [t] (= label (:label t))) (:targets config)))
        caps (:caps t)
        declared (when (map? caps) (get caps leg))]
    (when (nil? t) (fail :build-jank/no-target (str "no target " label " in bazel.vs.edn :targets") {:label label}))
    (when (nil? declared)
      (fail :build-jank/no-declared-caps
            (str "jank target " label " declares no :caps {:jank #{…}} — jank has no Layer-1 tagger") {:label label}))
    declared))

(defn compare-proof
  "declared (a set of registry names) × a build-proof result -> {:leg :jank :tagger :none :inferred nil
   :declared :proven :headroom #{declared − proven} :over [{:capability c :imports [\"module/name\" …]} …]}."
  [declared p]
  (let [proven (:proven p)
        over-caps (sort (filter (fn [c] (not (contains? declared c))) proven))
        over (mapv (fn [c]
                     {:capability c
                      :imports (vec (distinct (map (fn [r] (str (:module r) "/" (:name r)))
                                                   (filter (fn [r] (contains? (:caps r) c)) (:imports p)))))})
                   over-caps)]
    {:leg leg
     :tagger :none
     :inferred nil
     :declared declared
     :proven proven
     :headroom (into #{} (filter (fn [c] (not (contains? proven c))) declared))
     :over over}))

(defn prove
  "Prove the built jank module bytes b against declared: build-proof's prove-module! (unknown import refuses),
   then compare-proof. Never throws for an over-declared import — see prove!."
  [declared b]
  (compare-proof declared (proof/prove-module! b)))

(defn prove!
  "prove, refusing proven ⊄ declared: ex-info :build-jank/undeclared-capability naming each capability and the
   import that proved it. Returns the result when the proven set sits inside the declaration."
  [declared b]
  (let [r (prove declared b)]
    (when (seq (:over r))
      (fail :build-jank/undeclared-capability
            (str "jank module imports exceed its declared caps: "
                 (str/join "; " (map (fn [o] (str (:capability o) " (proved by " (str/join ", " (:imports o)) ")"))
                                     (:over r))))
            {:over (:over r) :declared declared :proven (:proven r)}))
    r))

(defn lock-caps
  "The §3.2 lockfile :caps entry for a proven jank target: {label {:jank proven}} — the proven set ships."
  [label r]
  {label {leg (:proven r)}})
