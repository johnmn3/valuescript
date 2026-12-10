(ns vs.toolchain.session-hook
  "vs.toolchain.session-hook — THE SESSION's engine-B hook (Bazel build-out W2-C, IMPL-PLAN §2.3 / §3.4): after each eval batch
   the changed forms' namespaces and their new source digests go to vs.build-engine (W2-B), the engine plans, each
   VS-leg action executes on THE SESSION's own request path (the fast loop: the form sent as one request, records
   installed, nothing recompiled the session would not compile), its result and log go through vs.toolchain.build-cas
   (W2-A: tier 1 memory, tier 2 disk, tier 3 read-only stub), and each action's {:label :key :tier :hit|:built :ms}
   lands in the engine's log and the session report.

   WHERE. §2.3 names src/vs/session.vs for these hooks; at the base that file is vs.session, the cookie/HMAC library,
   and THE SESSION's eval loop is the builder guest (compiler territory). This namespace is the hook's body;
   toolchain/session-start.vs hands it the session's data (cache dir, builder image digest) and calls it once a
   request. Placement RULED (John, 2026-11-29, Coordinator 8:29 AM ET): src/vs/session.vs stays build-agnostic, the hooks live on the
   toolchain side (this namespace), and all build functionality stays drivable from the REPL (vs.toolchain.repl-build,
   toolchain/build-repl.vs).

   UNITS. Default :unit :ns (W2-B, John Nov 28): a session's unit is the namespace its forms are evaluated in. A unit's
   digest is vs.toolchain.build-keys/unit-digest (§3.3, members sorted) whose one source member is the canonical digest
   of the ORDERED sequence of the forms the session has evaluated in that namespace (the session's state for that
   namespace is exactly that sequence, so a reorder is an edit); :records stays empty at
   hook time (the records are written after the session, by harvest). Deps come from the ns form's requires
   (vs.toolchain.build-gen/parse-ns), kept only between namespaces this session has seen: a required namespace the
   session did not evaluate is installed from records, not a session unit.

   KEYS. The engine keys the action (vs.build-engine key-inputs → vs.toolchain.build-keys/action-key): the hook sets each
   unit's action fields once (eng/set-action: :rule :vs.session/eval-1, :tool {:id \"valuescript-builder\" :digest <builder
   image digest>}, :cmd [\"session\" \"eval\"], :env {}, :grant nil); key-inputs adds the dependency unit digests and the
   unit's own. The plan's :key IS the key of the executed action and of its CAS manifest.

   LABELS. A unit's id is its namespace symbol (the engine's ids); its :label is the build-gen label of that namespace
   (//<dir>:<ns>) when the handoff names a project root (VS_BUILD_PROJECT → vs.toolchain.build-gen/generate-project), else
   the namespace's name.

   OUTPUT. The action's output is the session's rows for the request less the clock's fields (measured: T rows whole,
   V field 7, D field 6 vary between identical sessions); the raw rows are the action's log blob.

   Off unless the handoff says on (VS_ENGINE_B=1): open returns nil and nothing here runs. New namespace: no records
   (W0-B ruling)." {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.build-engine :as eng]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-gen :as gen]))

(def rule :vs.session/eval-1)

(defn- env [k] (let [v (System/getenv k)] (when (and v (not= v "")) v)))

(defn project-labels
  "{ns-symbol → build-gen label} for the project at root (vs.toolchain.build-gen/generate-project), {} when root is nil"
  [root]
  (if (nil? root) {} (into {} (map (fn [t] [(:ns t) (:label t)]) (:targets (gen/generate-project root))))))

(defn open
  "the hook for a session, or nil when engine B is off. handoff: {:on bool :cas-root <tier-2 root> :remote <tier-3 dir
   or nil> :builder-digest <string> :labels {ns-symbol → label}?} — what toolchain/session-start.vs hands over (§2.3)"
  [handoff]
  (when (:on handoff)
    (let [t1 (cas/mem-tier)
          t2 (cas/disk-tier (:cas-root handoff))
          t3 (when (:remote handoff) (cas/remote-stub (:remote handoff)))]
      {:engine (eng/engine)
       :stack (cas/stack (vec (remove nil? [t1 t2 t3])))
       :t1 t1 :t2 t2
       :builder-digest (:builder-digest handoff)
       :labels (or (:labels handoff) {})
       :cur-ns (atom 'user)
       :forms (atom {})          ; ns symbol → [form source digest …], the session's evaluated sequence
       :report (atom [])})))

(defn handoff-from-env
  "the handoff's defaults from the environment: VS_ENGINE_B, VS_BUILD_CAS (else build-cas's default root beside the
   session cache), VS_BUILD_REMOTE, VS_BUILD_PROJECT (the project root whose build-gen labels name the units)"
  [builder-digest]
  (let [on (= (env "VS_ENGINE_B") "1")]
    {:on on
     :cas-root (cas/default-root)
     :remote (env "VS_BUILD_REMOTE")
     :labels (when on (project-labels (env "VS_BUILD_PROJECT")))
     :builder-digest builder-digest}))

(defn- ns-form [payload]
  (let [t (str/trim payload)] (when (str/starts-with? t "(ns ") (gen/parse-ns t))))

(defn unit-digest
  "the session unit's digest: §3.3's unit-digest with one source member, the canonical digest of the ORDERED form
   sequence (unit-digest sorts its members; the session's state is ordered)"
  [form-digests]
  (bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [(bk/canonical-digest (vec form-digests))]}))

(defn- action-fields [h]
  {:rule rule :tool {:id "valuescript-builder" :digest (:builder-digest h)} :cmd ["session" "eval"] :env {} :grant nil})

(defn plan!
  "one eval batch handed to the engine (§3.4 steps 1–3): the request's namespace and its new source digest -> the
   planned actions, each with the engine's key, or [] for a request that changes no form (stat, dump, quit, and a bare
   `(ns x)` that only switches back into a namespace this session has already evaluated — it defines nothing)"
  [h op payload]
  (if-not (contains? #{"eval" "load"} op)
    []
    (let [parsed (when (= op "eval") (ns-form payload))
          nsym (when parsed (symbol (str (:name parsed))))
          switch? (and parsed (contains? @(:forms h) nsym)
                       (= (str/trim payload) (str "(ns " nsym ")")))
          _ (when parsed (reset! (:cur-ns h) nsym))
          ns @(:cur-ns h)]
      (if switch?
        []
        (let [_ (swap! (:forms h) update ns (fn [v] (conj (or v []) (cas/digest payload))))
              seen (set (keys @(:forms h)))
              d (unit-digest (get @(:forms h) ns))]
          (swap! (:engine h)
                 (fn [g]
                   (let [g (eng/add-unit g ns :ns)
                         g (assoc-in g [:units ns :label] (get (:labels h) ns (str ns)))
                         g (eng/set-action g ns (action-fields h))]
                     (reduce (fn [g r] (let [r (symbol (str r))] (if (contains? seen r) (eng/add-dep g ns r) g)))
                             g (when parsed (:requires parsed))))))
          (let [r (eng/edit @(:engine h) [ns] {(str "session:" ns) d} {ns d})]
            (reset! (:engine h) (:graph r))
            ;; the edited unit executes on this request; its dependents in the session are re-keyed (their inputs moved)
            (mapv (fn [a] (assoc a :self? (= (:unit a) ns))) (:actions (:plan r)))))))))

(defn- blank-field [row k]
  (let [f (str/split row #" ")] (if (> (count f) k) (str/join " " (assoc f k "_")) row)))

(defn output-bytes
  "the action's output: the request's rows a line, less the clock's fields (T rows dropped, V field 7 and D field 6 `_`)"
  [rows]
  (str/join (keep (fn [r] (cond (str/starts-with? r "T ") nil
                                 (str/starts-with? r "V ") (str (blank-field r 6) "\n")
                                 (str/starts-with? r "D ") (str (blank-field r 5) "\n")
                                 :else (str r "\n")))
                   rows)))

(defn lookups
  "each planned action looked up before the request is sent, through the CAS's tier stack (1 → 2 → 3, promoted):
   [[action [tier manifest]|nil] …]"
  [h actions]
  (mapv (fn [a] [a (cas/stack-get-manifest (:stack h) (:key a))]) actions))

(defn done!
  "the request answered: each action's outcome recorded — a miss is :built (its output and log into tiers 1 and 2), a
   hit is :hit at its tier, checked against the session's answer (a different answer is :diverged, never hidden) —
   settled in the engine as told (eng/settle-told: the log row and the :actions table agree with the CAS); the report
   lines, one an action"
  [h looked rows ms]
  (let [out (output-bytes rows) log (str/join (map (fn [r] (str r "\n")) rows)) od (cas/digest out)]
    (mapv (fn [[a hit]]
            (let [[tier m] hit
                  ;; a dependent re-keyed by the edit is not re-sent (the session links it through its vars): output ""
                  out (if (:self? a) out "")
                  od (if (:self? a) od (cas/digest ""))
                  outcome (cond (nil? hit) :built
                                (= od (:digest (get (:outputs m) "rows"))) :hit
                                :else :diverged)
                  _ (when (nil? hit)
                      (cas/record-action-tiers! [(:t1 h) (:t2 h)] (:key-inputs a) 0 log {"rows" out}))
                  ;; a miss is published to tiers 1 and 2: :built is labelled tier 2 (the harness contract, EXPECTED-action-log.txt)
                  tier (or tier 2)
                  _ (swap! (:engine h) eng/settle-told a tier outcome ms)
                  line (str "ACT " (pr-str {:label (:label a) :key (.slice (:key a) 0 12) :tier tier :outcome outcome :ms ms}))]
              (swap! (:report h) conj line)
              line))
          looked)))

(defn summary
  "the action log's counts for the session report: {:actions :built :hit :diverged :t1 :t2 :t3}"
  [h]
  (let [log (:log @(:engine h)) c (fn [f] (count (filter f log)))]
    {:actions (count log) :built (c #(= :built (:outcome %))) :hit (c #(= :hit (:outcome %)))
     :diverged (c #(= :diverged (:outcome %)))
     :t1 (c #(and (= :hit (:outcome %)) (= 1 (:tier %)))) :t2 (c #(and (= :hit (:outcome %)) (= 2 (:tier %))))
     :t3 (c #(and (= :hit (:outcome %)) (= 3 (:tier %))))}))
