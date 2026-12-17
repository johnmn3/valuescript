(ns vs.build-engine
  "vs.build-engine — engine B core (Bazel build-out W2-B, IMPL-PLAN §3.4 steps 1–3 only).

   SCOPE. This namespace holds the session graph, computes a dirty set from an edit, prunes it, and emits an action
   plan plus the Bazel-shaped action log. It does not execute actions and it does not install artifacts — that is
   W2-C's session integration. Wave 2 is on light prep until Toby signals that Wave 1's gate is green: this file is
   the design note and the local scaffolding. No Bazel runs here.

   PATH. Plan §2.1 places this file at src/vs/build_engine.vs, namespace vs.build-engine, beside vs.build-dispatch
   and vs.build-install. The W2-B brief names src/vs/toolchain/build_engine.vs. The plan of record wins; the brief
   path is banked as drift (the brief is the dispatch prompt as issued). The gate line names test/vs/build_engine_test.vs;
   plan §4.1 names test/vs/build/build_engine_test.vs. The test follows the gate line and W2-A's precedent
   (test/vs/build_cas_test.vs).

   UPSTREAMS (as of this note).
   - W1-A vs.toolchain.build-model (schema/validation, §3.1): branch claude/bazel-w1-model is absent. Targets in
     the graph are plain maps matching the schema: {:label :rule :unit :caps :deps …}. Compose when the branch lands;
     drift is a defect measurement, never silent.
   - W1-B vs.toolchain.build-keys (action keys and unit digests, §3.3): branch claude/bazel-w1-keys is absent.
     Plan entries carry the :key-inputs map the key function will hash; :key stays nil until that namespace lands.
     A synthetic test may use a local stand-in, never reported as the real key.
   - W2-A vs.toolchain.build-cas (action/result storage, §3.3): branch claude/bazel-w2-cas @
     429a2ddc24777e7e0703ed0a244e486a4d88f5e7 is real. Public surface used later: disk-tier / mem-tier / stack,
     put! / get-blob / has?, put-manifest! / get-manifest, record-action!, action-log. Unit vocabulary agrees
     (#{:ns :record :lib}, default :ns). Not merged during the Wave-1 hold so this branch stays lane-files-only;
     merge at compose time and require the real namespace, do not copy it.

   GRAPH ATOM. One atom holding
     {:targets     {label → target}
      :units       {unit-id → {:digest :records :kind :ns :sister :label}}
      :deps        {unit-id → #{unit-id}}   ;; the units this unit depends on
      :dependents  {unit-id → #{unit-id}}   ;; reverse: units that depend on this unit
      :record->unit {record-id → unit-id}
      :actions     {key → {:state :hit|:built|:failed :outputs :label :unit}}
      :sources     {path → digest}
      :log         [{:label :key :tier :hit|:built :ms} …]}
   The plan names eve.alpha for this atom. The tree's eve-atom tests use atom / swap! / deref; scaffolding uses
   atom. An edit batch is one swap! transaction.

   UNITS (John, Nov 28). Default :unit :ns — every var in a namespace is one unit. :record is kernel/hot forms
   only; :lib is cold vendored subtrees. An ns-unit digest is the hash of its sorted native record digests (plus
   source digests), per §3.3, computed by W1-B when it lands. This file stores :digest and :records; it does not
   invent a second digest function.

   UNIT GRAPH DERIVED FROM THE VAR GRAPH (DP-1). A var-graph is {var-id → #{var-id}} (the analyzer's reference
   graph, consumed as-is — src/vs/analyzer.vs is not edited unless DP-1's measurement authorizes a unit-graph
   export). derive-unit-graph groups vars by namespace into :ns units and lifts a var-ref across namespaces into
   a unit edge. Default: re-derive per batch. DP-1 measures the cost of that derivation, per batch, on the real
   VS tree (batch size, cost, load1 on every row) and closes at the Wave 2 gate. Switch to a maintained second
   graph only on those numbers. Not measured under this hold (a real-tree run is a heavy job; file it through
   JOB-QUEUE.md when the hold lifts).

   EDIT FLOW (§3.4 steps 1–3).
   1. The session hands this engine the changed forms' namespaces and the new source digests (the session.vs hook
      is W2-C's). edit applies those digests to :sources and seeds the dirty set with the units of those namespaces.
   2. Dirty set: the reverse-transitive closure over :dependents, seeded by those units. Change-pruned: walk the
      dirty units with dependencies first; recompute each unit's digest; a unit whose digest is unchanged has its
      dependents (the whole dependent cone) dropped from the dirty set. The unit itself stays if it was seeded, so
      the digest was actually recomputed. Record-level pruning (planned, same walk): a recompiled unit whose
      relevant record-subset digests are unchanged prunes dependents that only reach those records — the engine
      keeps :record->unit and :dependents as the two maps §3.3 names.
   3. Plan: the remaining dirty units, topologically ordered (dependencies first), each becoming one action. An
      action is {:label :unit :key :key-inputs :deps}. The action log's entry shape is {:label :key :tier
      :hit|:built :ms} — the REPL-time log Wave 2's gate compares against a Bazel log. The :hit|:built field is stored as :outcome. This engine appends a log
      entry only when told the action's outcome (hit or built, with its tier and ms). Execution and CAS-put are
      W2-C's; W2-A stores a separate disk action log under the CAS root, which is the persist of those outcomes,
      not a second schema.

   PRUNING GATE. Edit a leaf form: the plan contains exactly that leaf's unit plus its true dependents — nothing
   else. True dependents are the units whose inputs actually change. An unrelated unit, even in the same graph,
   is not planned. Asserted exactly in test/vs/build_engine_test.vs, on a synthetic graph now; on the miniature
   fixture's VS leg (test/fixtures/build/, plan §4.2) when that fixture lands (it is not in the tree at db4f8f98).

   RECORDS. New namespace, no records (W0-B ruling; source + test only).

   BASE. Cut from claude/zealous-lamport-t99phl @ db4f8f98266c59265d7457b0a956b46f9ab2db7c. Brief step zero named
   f739af1e; README and the coordinator supersede that. Discriminator: db4f8f98 is the docs-only C7-STATUS.md
   change, parent f739af1e.

   SEAMS (W1-A / W1-B). This compose branch merges claude/bazel-w1-model @ becf669238 and
   claude/bazel-w1-keys @ fa9ac42491. unit-digest and action-key are the real W1-B functions
   (canonical EDN, §3.3). :key-seam is :build-keys. unit-kinds is vs.toolchain.build-model/units
   (#{:ns :record :lib}). key-inputs :inputs is a vector of unit-digest strings in unit-id sort
   order, matching action-key's contract. The unit's own digest stays on the graph unit."
  (:require [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-model :as mdl]
            [vs.toolchain.build-cas :as cas]))

;; ── graph ────────────────────────────────────────────────────────────────────────────────────────────────────

(def unit-kinds mdl/units)

(defn unit-kind
  "the unit granularity: :ns when absent; :record (kernel/hot) or :lib (cold vendored) when named; else :invalid"
  [k]
  (let [k (if (nil? k) :ns k)]
    (if (contains? unit-kinds k) k :invalid)))

;; ── W1-B seams (real vs.toolchain.build-keys functions) ────────────────────────────────────────────────────

(defn empty-graph
  "the session graph with every map and the log empty"
  []
  {:targets {}
   :units {}
   :deps {}
   :dependents {}
   :record->unit {}
   :actions {}
   :sources {}
   :log []})

(defn engine
  "a session engine: one atom holding the graph"
  []
  (atom (empty-graph)))

(defn add-unit
  "graph with unit id registered (kind defaults to :ns). An :invalid kind leaves the graph unchanged"
  [g id kind]
  (let [k (unit-kind kind)]
    (if (= k :invalid)
      g
      (let [prev (get (:units g) id)
            rec  (if (map? prev) prev {})]
        (assoc-in g [:units id] (assoc rec :kind k :id id))))))

(defn add-dep
  "graph with edge from-id depends-on to-id (both units must already be present). No self-edges"
  [g from-id to-id]
  (if (or (= from-id to-id)
          (not (contains? (:units g) from-id))
          (not (contains? (:units g) to-id)))
    g
    (-> g
        (assoc-in [:deps from-id] (conj (or (get (:deps g) from-id) #{}) to-id))
        (assoc-in [:dependents to-id] (conj (or (get (:dependents g) to-id) #{}) from-id)))))

(defn set-digest
  "graph with unit id's digest recorded (and optional :records). Unknown units are left alone"
  [g id digest]
  (if (contains? (:units g) id)
    (assoc-in g [:units id :digest] digest)
    g))

(defn set-source
  "graph with path's source digest recorded"
  [g path digest]
  (assoc-in g [:sources path] digest))

;; ── var graph → unit graph (DP-1's derivation) ───────────────────────────────────────────────────────────────

(defn- slash-i
  "the index of the first / in s, or -1"
  [s]
  (loop [i 0]
    (cond (>= i (vs.core/byte-count s)) -1
          (= (.charCodeAt s i) 47) i
          :else (recur (inc i)))))

(defn ns-of
  "the namespace of a var-id: the keyword or symbol namespace, or the string before the first /; else the id itself"
  [v]
  (cond
    (keyword? v) (if (namespace v) (keyword (namespace v)) v)
    (symbol? v)  (if (namespace v) (symbol (namespace v)) v)
    (string? v)  (let [i (slash-i v)] (if (neg? i) v (vs.core/byte-subs v 0 i)))
    :else        v))

(defn- members-index
  "unit-id → #{var-id} for every var in var-graph"
  [var-graph]
  (reduce (fn [m v]
            (let [u (ns-of v)]
              (assoc m u (conj (or (get m u) #{}) v))))
          {}
          (keys var-graph)))

(defn- referrers-index
  "var-id → #{var-id} that list it as a dependency"
  [var-graph]
  (reduce (fn [idx v]
            (reduce (fn [idx d]
                      (assoc idx d (conj (or (get idx d) #{}) v)))
                    idx
                    (or (get var-graph v) #{})))
          {}
          (keys var-graph)))

(defn- dest-counts
  "map of dest-unit → number of references from src-unit in deps (no self)"
  [src deps]
  (reduce (fn [m w]
            (let [d (ns-of w)]
              (if (= d src) m (assoc m d (inc (or (get m d) 0))))))
          {}
          (or deps #{})))

(defn- edge-n-of
  "from-unit → {to-unit → count} over the whole var-graph"
  [var-graph]
  (reduce (fn [idx v]
            (let [src (ns-of v)
                  cs (dest-counts src (get var-graph v))]
              (reduce (fn [idx d]
                        (assoc-in idx [src d] (+ (or (get-in idx [src d]) 0) (get cs d))))
                      idx
                      (keys cs))))
          {}
          (keys var-graph)))

(defn derive-unit-graph
  "a fresh graph of :ns units derived from var-graph, a map of var-id → #{var-id} of references.
   Vars in the same namespace share one unit (the namespace). A reference that crosses namespaces becomes a
   unit edge. The graph stores :vars so apply-var-edit can update it incrementally. Edit indexes
   (:members, :referrers, :edge-n) are not built here — call index-unit-graph, or apply-var-edit
   which indexes if needed, so a full derive stays the shape-only cost."
  [var-graph]
  (let [vars (keys var-graph)
        g0   (reduce (fn [g v] (add-unit g (ns-of v) :ns)) (empty-graph) vars)
        g1   (reduce (fn [g v]
                       (let [src (ns-of v)]
                         (reduce (fn [g w]
                                   (let [dst (ns-of w)]
                                     (if (= src dst) g (add-dep g src dst))))
                                 g
                                 (or (get var-graph v) #{}))))
                     g0
                     vars)]
    (assoc g1 :vars var-graph)))

(defn index-unit-graph
  "g with :members, :referrers and :edge-n for apply-var-edit. Idempotent when they are already present.
   Reads :vars (or an empty map). This is the one-time cost of preparing a derived graph for incremental edits;
   it is not part of derive-unit-graph."
  [g]
  (if (and (:vars g) (:members g) (:referrers g) (:edge-n g))
    g
    (let [vg (or (:vars g) {})]
      (assoc g :vars vg
             :members (members-index vg)
             :referrers (referrers-index vg)
             :edge-n (edge-n-of vg)))))

(defn unit-shape
  "the unit-level shape of g, for exact comparison: unit ids, :deps and :dependents, empty sets dropped"
  [g]
  {:units (set (keys (:units g)))
   :deps (into {} (filter (fn [e] (let [v (second e)] (and v (seq v)))) (:deps g)))
   :dependents (into {} (filter (fn [e] (let [v (second e)] (and v (seq v)))) (:dependents g)))})

(defn- set-outs
  "graph with unit from's outgoing deps exactly dests (no self-edges). :dependents is kept in sync.
   A dest that is not a unit is ignored. Empty outgoing is dropped, not stored as #{}."
  [g from dests]
  (let [old (or (get (:deps g) from) #{})
        dests (set (filter (fn [d] (and (not= d from) (contains? (:units g) d))) dests))
        gone (reduce disj old dests)
        added (reduce disj dests old)
        g (reduce (fn [g to]
                    (let [ds (disj (or (get (:dependents g) to) #{}) from)]
                      (if (empty? ds)
                        (update g :dependents dissoc to)
                        (assoc-in g [:dependents to] ds))))
                  g gone)
        g (reduce (fn [g to]
                    (assoc-in g [:dependents to] (conj (or (get (:dependents g) to) #{}) from)))
                  g added)]
    (if (empty? dests)
      (update g :deps dissoc from)
      (assoc-in g [:deps from] dests))))

(defn- drop-unit
  "graph with unit id and every edge to or from it removed. :vars / :members are left to the caller.
   :edge-n rows for this unit (outgoing and incoming) are cleared."
  [g id]
  (let [incoming (or (get (:dependents g) id) #{})
        g (set-outs g id #{})
        g (reduce (fn [g from]
                    (set-outs g from (disj (or (get (:deps g) from) #{}) id)))
                  g incoming)
        g (update g :edge-n dissoc id)
        g (reduce (fn [g from]
                    (let [row (dissoc (or (get-in g [:edge-n from]) {}) id)]
                      (if (empty? row)
                        (update g :edge-n dissoc from)
                        (assoc-in g [:edge-n from] row))))
                  g incoming)]
    (-> g
        (update :units dissoc id)
        (update :deps dissoc id)
        (update :dependents dissoc id))))

(defn- unit-dests
  "the set of other units that unit depends on, from members' var deps in vars"
  [vars members unit]
  (reduce (fn [s v]
            (reduce (fn [s w]
                      (let [d (ns-of w)]
                        (if (or (= d unit) (nil? (get members d)) (empty? (get members d)))
                          s
                          (conj s d))))
                    s
                    (or (get vars v) #{})))
          #{}
          (or (get members unit) #{})))

(defn- retract-refs
  "referrers index without v as a referrer of each dep in old-deps"
  [idx v old-deps]
  (reduce (fn [idx d]
            (let [s (disj (or (get idx d) #{}) v)]
              (if (empty? s) (dissoc idx d) (assoc idx d s))))
          idx
          (or old-deps #{})))

(defn- assert-refs
  "referrers index with v as a referrer of each dep in new-deps"
  [idx v new-deps]
  (reduce (fn [idx d]
            (assoc idx d (conj (or (get idx d) #{}) v)))
          idx
          (or new-deps #{})))


(defn- bump-edge
  "graph with the from→to edge count increased by delta (may be negative). The :deps / :dependents
   bit is set when the count goes from 0 to positive, and cleared when it falls to 0."
  [g from to delta]
  (if (or (zero? delta) (= from to) (not (contains? (:units g) to)) (not (contains? (:units g) from)))
    g
    (let [n0 (or (get-in g [:edge-n from to]) 0)
          n1 (+ n0 delta)
          g  (if (<= n1 0)
               (let [row (dissoc (or (get (:edge-n g) from) {}) to)
                     g (if (empty? row)
                         (update g :edge-n dissoc from)
                         (assoc-in g [:edge-n from] row))]
                 g)
               (assoc-in g [:edge-n from to] n1))]
      (cond (and (<= n0 0) (> n1 0))
            (-> g
                (assoc-in [:deps from] (conj (or (get (:deps g) from) #{}) to))
                (assoc-in [:dependents to] (conj (or (get (:dependents g) to) #{}) from)))
            (and (> n0 0) (<= n1 0))
            (let [g (-> g
                        (assoc-in [:deps from] (disj (or (get (:deps g) from) #{}) to))
                        (assoc-in [:dependents to] (disj (or (get (:dependents g) to) #{}) from)))
                  g (if (empty? (get (:deps g) from)) (update g :deps dissoc from) g)
                  g (if (empty? (get (:dependents g) to)) (update g :dependents dissoc to) g)]
              g)
            :else g))))

(defn- bump-counts
  "graph with every dest in counts (dest → n) bumped by scale (1 or -1) from from-unit"
  [g from counts scale]
  (reduce (fn [g d] (bump-edge g from d (* scale (get counts d))))
          g
          (keys (or counts {}))))

(defn apply-var-edit
  "unit graph g after applying put, a map of var-id → new dep set, or nil to remove that var.
   Only the put vars' outgoing unit-edge counts are adjusted (and empty units dropped). The
   unit-level result equals derive-unit-graph of the updated :vars. g may be empty (all adds)
   or a graph previously returned by derive-unit-graph or apply-var-edit. Missing edit indexes
   are built once via index-unit-graph."
  [g put]
  (let [g     (index-unit-graph g)
        vars0 (or (:vars g) {})
        mem0  (or (:members g) {})
        ref0  (or (:referrers g) {})
        en0   (or (:edge-n g) {})
        [vars1 mem1 ref1] (reduce
                           (fn [[vs mem ref] v]
                             (let [neu (get put v)
                                   old (get vs v)
                                   u   (ns-of v)]
                               (if (nil? neu)
                                 [(dissoc vs v)
                                  (let [ms (disj (or (get mem u) #{}) v)]
                                    (if (empty? ms) (dissoc mem u) (assoc mem u ms)))
                                  (-> ref (retract-refs v old) (dissoc v))]
                                 [(assoc vs v (set neu))
                                  (assoc mem u (conj (or (get mem u) #{}) v))
                                  (-> ref (retract-refs v old) (assert-refs v neu))])))
                           [vars0 mem0 ref0]
                           (keys put))
        present (set (keys mem1))
        g1 (reduce (fn [g u] (if (contains? (:units g) u) g (add-unit g u :ns)))
                   (assoc g :vars vars1 :members mem1 :referrers ref1 :edge-n en0)
                   present)
        ;; adjust edge counts for each put var (old deps out, new deps in) now that dest units exist
        g2 (reduce (fn [g v]
                     (let [u   (ns-of v)
                           old (dest-counts u (get vars0 v))
                           neu (if (nil? (get put v)) {} (dest-counts u (get vars1 v)))
                           g   (bump-counts g u old -1)]
                       (bump-counts g u neu 1)))
                   g1
                   (keys put))
        gone (filter (fn [u] (not (contains? present u))) (keys (:units g2)))]
    (reduce drop-unit g2 gone)))

(defn trans-close
  "the set of ids reachable from seeds (inclusive) by walking succ, a map of id → #{id}"
  [succ seeds]
  (loop [front (vec seeds) seen (set seeds)]
    (if (empty? front)
      seen
      (let [id   (peek front)
            more (reduce (fn [s x] (if (contains? seen x) s (conj s x)))
                         []
                         (or (get succ id) #{}))]
        (recur (into (pop front) more)
               (into seen more))))))

(defn dirty-set
  "the reverse-transitive closure over g's :dependents, seeded by units (the unpruned dirty set)"
  [g seeds]
  (trans-close (:dependents g) seeds))

(defn topo-units
  "ids in dependency-first order (a unit after the units it depends on). Only ids in `ids` are emitted.
   A cycle is broken by emitting the remaining ids in the order they became blocked, so a plan is never dropped."
  [g ids]
  (let [want (set ids)
        deps (fn [id] (filter (fn [d] (contains? want d)) (or (get (:deps g) id) #{})))]
    (loop [remain want
           ready  (vec (filter (fn [id] (empty? (filter (fn [d] (contains? remain d)) (deps id)))) remain))
           out    []]
      (if (empty? ready)
        (if (empty? remain) out (into out remain))
        (let [id     (nth ready 0)
              ready* (subvec ready 1)
              rem*   (disj remain id)
              out*   (conj out id)
              unlocked (filter (fn [d]
                                 (and (contains? rem* d)
                                      (empty? (filter (fn [x] (contains? rem* x)) (deps d)))
                                      (not (some (fn [x] (= x d)) ready*))))
                               (or (get (:dependents g) id) #{}))]
          (recur rem* (into ready* unlocked) out*))))))

(defn prune-dirty
  "the dirty units that still need a plan, walking dependency-first. digests is {unit-id → new-digest}.
   A unit whose new digest equals the digest already stored has its dependent cone dropped. A unit with no
   new digest is treated as changed (it stays, and so do its dependents). Seeded units stay even when their
   digest is unchanged, so the edit that forced the recompute is visible in the plan; only the dependents
   are pruned in that case."
  [g dirty digests seeds]
  (let [order  (topo-units g dirty)
        seed?  (set seeds)
        drop-cone (fn [kept id]
                    (let [cone (disj (trans-close (:dependents g) #{id}) id)]
                      (reduce disj kept cone)))]
    (loop [ids order kept (set dirty)]
      (if (empty? ids)
        kept
        (let [id (nth ids 0)
              ids* (subvec (vec ids) 1)]
          (if-not (contains? kept id)
            (recur ids* kept)
            (let [neu (get digests id)
                  old (get-in g [:units id :digest])]
              (if (and (some? neu) (= neu old))
                (recur ids* (let [k* (drop-cone kept id)]
                              (if (contains? seed? id) (conj k* id) k*)))
                (recur ids* kept)))))))))

;; ── action plan and log ──────────────────────────────────────────────────────────────────────────────────────

(defn key-inputs
  "the map passed to vs.toolchain.build-keys/action-key (§3.3). :inputs is a vector of the
   dependency units' stored digest strings, in unit-id sort order (sort the ids, then take each
   digest), then the unit's own digest when it has one. §3.3's :inputs are the action's unit
   digests: without the unit's own, a dep-free edit keeps the same key (a stale hit). The own
   digest is not a separate :digest field of this map; it lives in :inputs and on the graph unit. :rule :tool :cmd :env
   :grant are the unit's action fields (set-action, W2-C D3b), nil until set — so the plan's :key is the key of the action
   that executes."
  [g id]
  (let [u    (get (:units g) id)
        kind (or (:kind u) :ns)
        dep-ids (sort (or (get (:deps g) id) #{}))
        ins  (mapv (fn [d] (get-in g [:units d :digest])) dep-ids)
        own  (:digest u)]
    {:rule (:rule u)
     :tool (:tool u)
     :cmd (:cmd u)
     :env (:env u)
     :inputs (if (some? own) (conj ins own) ins)
     :sister (or (:sister u) :vs)
     :unit kind
     :grant (:grant u)}))

(defn set-action
  "graph with unit id's action fields set (§3.3: :rule :tool {:id :digest} :cmd :env :grant) — the executor's
   (W2-C) description of how the unit's action runs, so key-inputs keys exactly that action"
  [g id fields]
  (update-in g [:units id] (fn [u] (merge (or u {:id id :kind :ns}) (select-keys fields [:rule :tool :cmd :env :grant])))))

(defn plan-entry
  "one planned action for unit id (no execution). :key is vs.toolchain.build-keys/action-key."
  [g id]
  (let [u  (get (:units g) id)
        ki (key-inputs g id)]
    {:label (or (:label u) id)
     :unit  id
     :key   (bk/action-key ki)
     :key-seam :build-keys
     :key-inputs ki
     :deps  (vec (or (get (:deps g) id) #{}))}))

(defn plan
  "the action plan for a dirty set: entries in dependency-first order, and the unit-id vector the pruning test
   asserts against. This produces a plan; it does not install and it does not write the CAS."
  [g dirty]
  (let [ids (topo-units g dirty)]
    {:units ids
     :actions (mapv (fn [id] (plan-entry g id)) ids)}))

(defn log-entry
  "one Bazel-shaped action-log row (§3.4): {:label :key :tier :outcome :ms}, :outcome one of outcomes"
  [label key tier outcome ms]
  {:label label :key key :tier tier :outcome outcome :ms ms})

(defn append-log
  "graph with a completed-action log entry appended. outcome is one of outcomes"
  [g label key tier outcome ms]
  (assoc g :log (conj (or (:log g) []) (log-entry label key tier outcome ms))))

(def outcomes "an action's outcomes in the log: :hit and :built (§3.4), and :diverged — a cache hit whose re-executed answer
   differs from the cached one (the executor checks; never reported as a hit)" #{:hit :built :diverged})

(defn- completed-action?
  "true when st is a finished action state (:hit or :built; a :diverged result is not reused)"
  [st]
  (or (= st :hit) (= st :built)))

(defn- cas-lookup
  "the W2-A manifest for key in g's :cas, or nil when there is no CAS or the key misses"
  [g key]
  (let [t (:cas g)]
    (when (and t key) (cas/get-manifest t key))))

(defn- cas-record!
  "g, after publishing a manifest for entry to g's :cas when present. The manifest is W1-B
   action-key of the entry's :key-inputs (the same map plan-entry hashed). No-op without :cas."
  [g entry]
  (let [t (:cas g)]
    (when (and t (nil? (cas/get-manifest t (:key entry))))
      ;; never over an existing manifest: this engine does not execute, so its {} outputs must not replace a real result
      (cas/put-manifest! t (cas/manifest (:key-inputs entry) 0 nil {})))
    g))

(defn settle-action
  "graph with one plan entry's outcome recorded. Lookup order: a completed result in :actions
   logs :hit at tier 1 (in-process, §3.4); else a manifest in g's :cas (a W2-A disk tier) logs
   :hit at tier 2 (skipped for a key whose :actions state is :diverged); else the log gets :built at tier 2, the key
   is stored in :actions, and a manifest is published to :cas when present and the key has none. This engine does not execute or install (W2-C).
   ms is told."
  [g entry ms]
  (let [key   (:key entry)
        label (:label entry)
        prev  (get (:actions g) key)]
    (cond (and prev (completed-action? (:state prev)))
          (append-log g label key 1 :hit ms)
          ;; a :diverged result (settle-told) is a cached answer known wrong: re-execute, never a CAS hit
          (and (not (= :diverged (:state prev))) (cas-lookup g key))
          (append-log g label key 2 :hit ms)
          :else
          (-> g
              (append-log label key 2 :built ms)
              (assoc-in [:actions key] {:state :built :tier 2 :label label :unit (:unit entry)})
              (cas-record! entry)))))

(defn settle-told
  "graph with one plan entry's outcome recorded as the EXECUTOR measured it (W2-C: the CAS lookup's tier, :hit,
   :built or :diverged) rather than inferred from :actions — the log row and the :actions table agree with the CAS"
  [g entry tier outcome ms]
  (when-not (contains? outcomes outcome)
    (throw (ex-info (str "build-engine: unknown outcome " (pr-str outcome)) {:outcome outcome})))
  (-> g
      (append-log (:label entry) (:key entry) tier outcome ms)
      (assoc-in [:actions (:key entry)] {:state outcome :tier tier :label (:label entry) :unit (:unit entry)})))

(defn settle-plan
  "graph after recording every action in plan, in plan order. See settle-action."
  [g plan ms]
  (reduce (fn [g e] (settle-action g e ms)) g (or (:actions plan) [])))


;; ── dispatch (§3.4 step 4): lookup → hit: install → miss: route → put + install ─────────────────────────────────
(defn run-entry
  "graph after ONE plan entry runs through §3.4 steps 3-5 with routes (all functions; the engine decides the order,
   the routes do the work):
     :execute  (fn [entry] → {:outcome :built|:diverged :tier t :route kw :outputs o :cas-outputs {name [digest size]}})
               — the miss path: the in-guest or host-Bazel route (vs.build-dispatch/engine-routes); a failure throws
     :install! (fn [entry outputs tier]) — install into the live session (W6-A); called on every hit and every build
   Order: a completed result in :actions → install, log :hit tier 1; else a manifest in g's :cas → install its
   outputs, log :hit tier 2 (never for a :diverged key); else :execute, then a manifest with the route's
   :cas-outputs is put to :cas (when present and the key has none), install, log the route's outcome and tier. The
   :actions entry keeps :outputs and :route. A route's ex-info propagates as the §3.4 failure shape
   {:label :key :tier :log-tail}."
  [g entry routes ms]
  (let [key (:key entry) label (:label entry) prev (get (:actions g) key)
        install! (or (:install! routes) (fn [_ _ _] nil))]
    (cond (and prev (completed-action? (:state prev)))
          (do (install! entry (:outputs prev) 1) (append-log g label key 1 :hit ms))
          (and (not (= :diverged (:state prev))) (cas-lookup g key))
          (let [m (cas-lookup g key)]
            (install! entry (:outputs m) 2)
            (append-log g label key 2 :hit ms))
          :else
          (let [r (try ((:execute routes) entry)
                       (catch :default e
                         (let [d (ex-data e)]
                           (throw (ex-info (str "build-engine: " label " failed: " (ex-message e))
                                           {:label label :key key :tier (or (:tier d) 2)
                                            :log-tail (or (:log-tail d) (ex-message e))})))))
                tier (or (:tier r) 2)
                outcome (or (:outcome r) :built)
                t (:cas g)]
            (when (and t (= outcome :built) (nil? (cas/get-manifest t key)))
              (cas/put-manifest! t (cas/manifest (:key-inputs entry) 0 nil (or (:cas-outputs r) {}))))
            (when (= outcome :built) (install! entry (:outputs r) tier))
            (-> (settle-told g entry tier outcome ms)
                (update-in [:actions key] assoc :outputs (:outputs r) :route (:route r)))))))

(defn run-plan
  "graph after every entry of plan runs (run-entry), in plan order — dependency-first, so a dependent installs after
   what it depends on"
  [g plan routes ms]
  (reduce (fn [g e] (run-entry g e routes ms)) g (or (:actions plan) [])))

(defn edit
  "one edit transaction on graph g: apply source-digests ({path → digest}), seed dirty from seeds (unit ids),
   prune with new-digests ({unit-id → digest}), and return {:graph :dirty :plan}. The graph's unit digests are
   updated to the new ones for every unit still in the (possibly pruned) dirty set, and for every seeded unit
   whose digest was recomputed. No action is executed."
  [g seeds source-digests new-digests]
  (let [g1    (reduce (fn [g [p d]] (set-source g p d)) g (or source-digests {}))
        dirty0 (dirty-set g1 seeds)
        dirty  (prune-dirty g1 dirty0 (or new-digests {}) seeds)
        g2    (reduce (fn [g id]
                        (if-let [d (get new-digests id)]
                          (set-digest g id d)
                          g))
                      g1
                      (into dirty seeds))]
    {:graph g2 :dirty dirty :plan (plan g2 dirty)}))
