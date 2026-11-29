(ns vs.toolchain.repl-build
  "vs.toolchain.repl-build — engine B's build, driven from the REPL (Bazel build-out W2-C; John's ruling 2026-11-29: the
   session stays build-agnostic, ALL build functionality remains drivable from the REPL). A project root (bazel.vs.edn or
   the default `src` paths — vs.toolchain.build-gen/generate-project) becomes vs.build-engine's unit graph (one :ns unit a
   VS-sister target, labelled by build-gen, deps by its requires); build! plans the dirty units (engine B: edit → dirty →
   prune → plan), looks each action up through vs.toolchain.build-cas's tiers (1 memory → 2 disk → 3 read-only stub,
   stack-get-manifest), executes a miss as the VS leg and publishes its result to tiers 1 and 2, and settles every
   outcome in the engine (settle-told) so the action log is §3.4's {:label :key :tier :outcome :ms}.

   THE REPL. Every function below is a plain value: toolchain/build-repl.vs (the REPL engine over vs.repl.session with
   this namespace compiled in) installs repl-fns as the REPL's host names (user/<name>, known in every namespace), so
   (open! \"…/mini\") (build!) (plan) (action-log) (cache-status) answer at the prompt. Interpreted, this namespace does not
   load (its closure uses arrays and the kernel's sha256 row, which the REPL's vocabulary does not reach) — that is why the
   engine carries it compiled.

   THE VS LEG. :exec :read (default) reads the unit's source and answers its form count and digest; :exec :load also
   load-files it into the running program (the REPL engine's session: the namespace is live at the prompt after a build).
   The output is canonical EDN {:ns :forms :src}; a load that throws is exit 1 with the error as its log.

   KEYS. The engine's: bk/action-key of {:rule :vs.build/vs-leg-1 :tool {:id \"vs.toolchain.repl-build\" :digest \"vs-leg-1\"}
   :cmd [\"vs-leg\" <src path>] :env {} :inputs <dep unit digests + own> :sister :vs :unit :ns :grant nil}; a unit's digest
   is bk/unit-digest over its source's bytes digest. New namespace: no records (W0-B)." {:vs/lang true}
  (:require [vs.build-engine :as eng]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-gen :as gen]
            [vs.toolchain.session :as s]
            [vs.toolchain.session-hook :as hook]))

(def rule :vs.build/vs-leg-1)
(def tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"})

(def state (atom nil))

(defn- now [] (System/currentTimeMillis))

(defn- need [] (or (when (:t1 @state) @state) (throw (ex-info "repl-build: no project open — (open! <root>) first" {}))))

(defn unit-digest "a source text's unit digest (§3.3)" [src]
  (bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [(cas/digest src)]}))

(defn vs-targets "the project's VS-sister targets (build-gen)" [root]
  (filterv (fn [t] (some (fn [x] (= x :vs)) (:sisters t))) (:targets (gen/generate-project root))))

(defn project-graph
  "the engine graph of the project at root: a unit a VS target (id its ns symbol, :label its build-gen label, :path its
   source), its action fields set, deps by the targets' :deps labels"
  [root]
  (let [targets (vs-targets root)
        by-label (into {} (map (fn [t] [(:label t) (:ns t)]) targets))
        g (reduce (fn [g t]
                    (let [id (:ns t) p (first (:srcs t))]
                      (-> g (eng/add-unit id :ns)
                          (assoc-in [:units id :label] (:label t))
                          (assoc-in [:units id :path] p)
                          (eng/set-action id {:rule rule :tool tool :cmd ["vs-leg" p] :env {} :grant nil}))))
                  (eng/empty-graph) targets)]
    (reduce (fn [g t] (reduce (fn [g d] (if-let [dn (get by-label d)] (eng/add-dep g (:ns t) dn) g)) g (:deps t)))
            g targets)))

(defn cache-status
  "the CAS as this build sees it: {:cas <tier-2 root> :remote <tier-3 dir|nil> :tier1 <manifests in memory>
   :tier2 <manifests on disk> :log-lines <tier-2 action-log lines>}"
  []
  (let [st (need) t2 (:t2 st)]
    {:cas (:root t2) :remote (when (:t3 st) (:root (:t3 st)))
     :tier1 (count @(:acs (:t1 st)))
     :tier2 (count (filter (fn [n] (not (let [k (count n)] (and (> k 3) (= (subs n (- k 3)) ".ok"))))) (or (cas/list-dir (str (:root t2) "/ac")) [])))
     :log-lines (count (cas/action-log t2))}))

(defn open!
  "open the project at root for REPL builds. opts: :cas <tier-2 root> (else build-cas's default), :remote <tier-3 dir>,
   :exec :read|:load. A fresh engine graph (no :actions): what the CAS holds decides hits. -> the project's units"
  ([root] (open! root {}))
  ([root opts]
   (let [t1 (cas/mem-tier)
         t2 (cas/disk-tier (or (:cas opts) (cas/default-root)))
         t3 (when (:remote opts) (cas/remote-stub (:remote opts)))]
     (reset! state {:root root :graph (project-graph root) :t1 t1 :t2 t2 :t3 t3
                    :stack (cas/stack (vec (remove nil? [t1 t2 t3]))) :exec (or (:exec opts) :read)})
     {:project root :units (mapv (fn [[_ u]] (:label u)) (sort-by (fn [[id _]] (str id)) (:units (:graph @state))))})))

(defn- source [st u] (or (cas/read-file (str (:root st) "/" (:path u))) ""))

(defn- edit-of
  "engine B's edit for the project's current sources: the units whose source digest moved (all, on a fresh graph)"
  [st]
  (let [g (:graph st)
        ds (into {} (map (fn [[id u]] [id (unit-digest (source st u))]) (:units g)))
        seeds (set (filter (fn [id] (not= (get ds id) (get-in g [:units id :digest]))) (keys ds)))]
    (eng/edit g seeds
              (into {} (map (fn [id] [(get-in g [:units id :path]) (get ds id)]) seeds))
              (into {} (map (fn [id] [id (get ds id)]) seeds)))))

(defn plan
  "what build! would run now, executing nothing: the planned actions' labels in dependency order"
  []
  (mapv :label (:actions (:plan (edit-of (need))))))

(defn- execute
  "the VS leg of action a: [exit output log]"
  [st a]
  (let [u (get-in st [:graph :units (:unit a)])
        p (str (:root st) "/" (:path u))
        src (source st u)
        loaded (when (= :load (:exec st))
                 (try (load-file p) nil (catch Exception e (str "load-file " p ": " (ex-message e)))))
        out (bk/canonical-edn {:ns (str (:unit a)) :forms (count (s/split-forms-text (s/universal-newlines src)))
                               :src (cas/digest src)})]
    (if loaded [1 out loaded] [0 out (str "vs-leg " (:path u) " ok\n")])))

(defn- short-row [e] (assoc e :key (subs (:key e) 0 12)))

(defn build!
  "one engine-B build of the open project: plan (dirty units, pruned, dependency order), look each action up through the
   CAS tiers, execute a miss and publish it to tiers 1 and 2, settle every outcome in the engine -> this build's action
   log rows (keys shortened to 12) and their counts"
  []
  (let [st (need)
        r (edit-of st)]
    (swap! state assoc :graph (:graph r))
    (let [rows (mapv (fn [a]
                       (let [t0 (now)
                             hit (cas/stack-get-manifest (:stack @state) (:key a))
                             [tier outcome] (if hit
                                              [(nth hit 0) :hit]
                                              (let [[exit out log] (execute @state a)]
                                                (doseq [t [(:t1 @state) (:t2 @state)]]
                                                  (cas/record-action! t (:key-inputs a) exit log {"out" out}))
                                                [2 :built]))]
                         (swap! state update :graph eng/settle-told a tier outcome (- (now) t0))
                         (short-row (last (:log (:graph @state))))))
                     (:actions (:plan r)))
          c (fn [f] (count (filter f rows)))]
      {:actions rows
       :summary {:actions (count rows) :built (c (fn [e] (= :built (:outcome e)))) :hit (c (fn [e] (= :hit (:outcome e))))
                 :t1 (c (fn [e] (and (= :hit (:outcome e)) (= 1 (:tier e)))))
                 :t2 (c (fn [e] (and (= :hit (:outcome e)) (= 2 (:tier e)))))
                 :t3 (c (fn [e] (and (= :hit (:outcome e)) (= 3 (:tier e)))))}})))

(defn action-log
  "the engine's action log since open!, every build's rows in order (keys shortened to 12)"
  []
  (mapv short-row (or (:log (:graph (need))) [])))

;; ── THE SESSION script, driven from the REPL through the toolchain-side hook (vs.toolchain.session-hook) ─────────

(defn session-requests
  "a session script as session-start exec spells it -> its requests: [:forms <path>] one [\"eval\" <form>] a top-level
   form of the file (session-start's split: s/split-forms-text over universal newlines), [:eval <text>] one [\"eval\" <text>]"
  [script]
  (vec (mapcat (fn [[op x]]
                 (if (= op :forms)
                   (mapv (fn [f] ["eval" f]) (s/split-forms-text (s/universal-newlines (str (or (cas/read-file x) "")))))
                   [["eval" x]]))
               script)))

(def session-evaluator
  "the :builder-digest the REPL's session actions are keyed by: the evaluator that answers them (the REPL's, not the
   builder guest's image)"
  "vs.repl.session/eval-input-1")

(defn session-run!
  "one scripted session over engine B, from the REPL, through the toolchain-side hook exactly as toolchain/session-start.vs
   drives it (hook/plan! → hook/lookups → the request → hook/done!): opts :cas <tier-2 root> :remote <tier-3 dir>
   :project <root whose build-gen labels name the units> :exec (fn [op payload] -> the request's rows), the evaluator
   (toolchain/build-repl.vs passes a fresh REPL session a run). -> {:requests n :actions <log rows, keys 12> :summary
   <hook/summary> :keys <sha-12 of the full key sequence> :last-answer <the last request's rows>}"
  [script opts]
  (let [ex (or (:exec opts) (throw (ex-info "session-run!: no :exec (the evaluator)" {})))
        h (hook/open {:on true :cas-root (or (:cas opts) (cas/default-root)) :remote (:remote opts)
                      :builder-digest session-evaluator :labels (hook/project-labels (:project opts))})
        reqs (session-requests script)]
    (let [answers (mapv (fn [[op payload]]
                          (let [looked (hook/lookups h (hook/plan! h op payload))
                                t0 (now)
                                rows (ex op payload)]
                            (hook/done! h looked rows (- (now) t0))
                            rows))
                        reqs)
          log (:log @(:engine h))]
      (swap! state assoc :session h)
      {:requests (count reqs)
       :actions (mapv short-row log)
       :summary (hook/summary h)
       :keys (subs (cas/digest (apply str (map :key log))) 0 12)
       :last-answer (last answers)})))

;; ── a TOLD session script (test/vs/build/miniature-session.edn: :units with digests, :steps edits) ─────────────

(defn script-graph
  "engine B's unit graph for a told script's :units (ids, kinds, starting digests, sources, deps)"
  [script]
  (let [g (reduce (fn [g u]
                    (let [g (eng/add-unit g (:id u) (or (:kind u) :ns))
                          g (if (:digest u) (eng/set-digest g (:id u) (:digest u)) g)]
                      (if (:source u) (eng/set-source g (:id u) (:source u)) g)))
                  (eng/empty-graph) (:units script))]
    (reduce (fn [g u] (reduce (fn [g d] (eng/add-dep g (:id u) d)) g (or (:deps u) []))) g (:units script))))

(defn script-run!
  "a told session script through engine B and the CAS tiers, from the REPL (the Wave-2 gate harness's W2-C driver):
   each :edit step is engine B's edit (dirty, told sources, told digests), each planned action looked up through the
   tiers (1 memory → 2 disk :cas → 3 read-only :remote, stack-get-manifest); a miss is published to tiers 1 and 2
   (:built, tier 2), a hit is :hit at its tier; settled as told (settle-told). The script is told, not executed: every
   row's :ms is 0. -> {:log <the engine's full {:label :key :tier :outcome :ms} rows> :summary {...}}"
  [script opts]
  (let [t1 (cas/mem-tier)
        t2 (cas/disk-tier (or (:cas opts) (cas/default-root)))
        t3 (when (:remote opts) (cas/remote-stub (:remote opts)))
        stack (cas/stack (vec (remove nil? [t1 t2 t3])))
        g (reduce (fn [g step]
                    (let [r (eng/edit g (set (:dirty step)) (or (:src step) {}) (or (:digests step) {}))]
                      (reduce (fn [g a]
                                (let [hit (cas/stack-get-manifest stack (:key a))]
                                  (when-not hit
                                    (doseq [t [t1 t2]]
                                      (cas/record-action! t (:key-inputs a) 0 "" {"out" (bk/canonical-edn {:unit (str (:unit a))})})))
                                  (eng/settle-told g a (if hit (nth hit 0) 2) (if hit :hit :built) 0)))
                              (:graph r) (:actions (:plan r)))))
                  (script-graph script) (:steps script))
        log (:log g)
        c (fn [f] (count (filter f log)))]
    {:log log
     :summary {:actions (count log) :built (c (fn [e] (= :built (:outcome e)))) :hit (c (fn [e] (= :hit (:outcome e))))
               :t1 (c (fn [e] (and (= :hit (:outcome e)) (= 1 (:tier e)))))
               :t2 (c (fn [e] (and (= :hit (:outcome e)) (= 2 (:tier e)))))
               :t3 (c (fn [e] (and (= :hit (:outcome e)) (= 3 (:tier e)))))}}))

;; ── Wave 3: engine B's action-key table (three-way key-equality proof) ────────────────────────────────────────

(defn key-table
  "engine B's action-key table for the open project's current sources (a REPL source-build's plan — the same
   plan build! would run). {:source :engine-b :keys {<build-gen label> <key>} :rows ({:label :key :inputs} sorted
   by label)}. :key is the engine's own action key (full 64-hex, from the plan entry, never recomputed here);
   :inputs is the action's unit-digest vector as action-key hashes it (sorted). Does not execute and does not
   mutate state. (open! root) first, or use export-key-table."
  []
  (let [actions (:actions (:plan (edit-of (need))))
        rows (vec (sort-by :label
                           (map (fn [a]
                                  {:inputs (vec (sort (or (:inputs (:key-inputs a)) [])))
                                   :key (:key a)
                                   :label (str (:label a))})
                                actions)))]
    {:source :engine-b
     :keys (into {} (map (fn [r] [(:label r) (:key r)]) rows))
     :rows rows}))

(defn key-table-text
  "the checked-in artifact body for table t: a header comment, then vs.toolchain.build-keys/canonical-edn,
   then a trailing newline (deterministic, no pr-str whitespace variance). The comment names the REAL
   fixture (test-fixtures/build/mini file bytes) and separates it from the Wave-2 gate's told
   placeholders \"core-1\"/\"app-1\" (EXPECTED-action-log.txt keys 54dd4395… / 82f95ed6…)."
  [t]
  (str ";; engine B key table: vs.toolchain.repl-build source-build (open! + plan) over the REAL\n"
       ";; test-fixtures/build/mini file bytes (three-way proof). NOT the Wave-2 gate's told\n"
       ";; placeholders \"core-1\"/\"app-1\" (miniature-session.edn), whose keys 54dd4395… / 82f95ed6…\n"
       ";; live only in test/vs/build/EXPECTED-action-log.txt.\n"
       (bk/canonical-edn t) "\n"))

(defn export-key-table
  "open the project at root (opts like open!) and return {:table <key-table> :text <key-table-text>}"
  ([root] (export-key-table root {}))
  ([root opts]
   (open! root opts)
   (let [t (key-table)]
     {:table t :text (key-table-text t)})))

(def repl-fns
  "the REPL's build vocabulary: name → fn, installed by toolchain/build-repl.vs (which gives session-run! its evaluator)"
  {"open!" open! "build!" build! "plan" plan "action-log" action-log "cache-status" cache-status
   "session-run!" session-run! "session-requests" session-requests "script-run!" script-run!
   "key-table" key-table "key-table-text" key-table-text "export-key-table" export-key-table})
