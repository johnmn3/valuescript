(ns vs.session-hook
  "vs.session-hook — THE SESSION's engine-B hook (Bazel build-out W2-C, IMPL-PLAN §2.3 / §3.4): after each eval batch
   the changed forms' namespaces and their new source digests go to vs.build-engine (W2-B), the engine plans, each
   VS-leg action executes on THE SESSION's own request path (the fast loop: the form sent as one request, records
   installed, nothing recompiled the session would not compile), its result and log go through vs.toolchain.build-cas
   (W2-A: tier 1 memory, tier 2 disk, tier 3 read-only stub), and each action's {:label :key :tier :hit|:built :ms}
   lands in the engine's log and the session report.

   WHERE. §2.3 names src/vs/session.vs for these hooks; at the base that file is vs.session, the cookie/HMAC library,
   and THE SESSION's eval loop is the builder guest (compiler territory). This namespace is the hook's body;
   toolchain/session-start.vs hands it the session's data (cache dir, builder image digest) and calls it once a
   request. Placement is the open QUESTION in bazel-grok/ds-lanes UPDATES.md — this file moves wherever the answer says.

   UNITS. Default :unit :ns (W2-B, John Nov 28): a session's unit is the namespace its forms are evaluated in. A unit's
   digest is vs.toolchain.build-keys/unit-digest over the source digests of the forms the session has evaluated in that
   namespace, in order (the session's state for that namespace is exactly that sequence); :records stays empty at
   hook time (the records are written after the session, by harvest). Deps come from the ns form's requires
   (vs.toolchain.build-gen/parse-ns), kept only between namespaces this session has seen: a required namespace the
   session did not evaluate is installed from records, not a session unit.

   KEYS. vs.toolchain.build-keys/action-key over {:rule :vs.session/eval-1 :tool {:id \"valuescript-builder\" :digest
   <builder image digest>} :cmd [\"session\" <op>] :env {} :inputs <dependency unit digests + the unit's own digest>
   :sister :vs :unit :ns :grant nil}. (The engine's key-inputs leaves the unit's own digest on the unit in the graph and its :rule :tool :cmd nil,
   so its own key would not move on an edit to a unit with no deps — the hook folds the own digest into :inputs and
   fills the rest. Drift D2/D3 in the lane REPORT.)

   OUTPUT. The action's output is the session's rows for the request less the clock's fields (measured: T rows whole,
   V field 7, D field 6 vary between identical sessions); the raw rows are the action's log blob.

   Off unless the handoff says on (VS_ENGINE_B=1): open returns nil and nothing here runs. New namespace: no records
   (W0-B ruling)." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.build-engine :as eng]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-gen :as gen]))

(def rule :vs.session/eval-1)

(defn- env [k] (let [v (System/getenv k)] (when (and v (not= v "")) v)))

(defn open
  "the hook for a session, or nil when engine B is off. handoff: {:on bool :cas-root <tier-2 root> :remote <tier-3 dir
   or nil> :builder-digest <string>} — what toolchain/session-start.vs hands over (§2.3)"
  [handoff]
  (when (:on handoff)
    (let [t1 (cas/mem-tier)
          t2 (cas/disk-tier (:cas-root handoff))
          t3 (when (:remote handoff) (cas/remote-stub (:remote handoff)))]
      {:engine (eng/engine)
       :tiers (vec (remove nil? [t1 t2 t3]))
       :t1 t1 :t2 t2
       :builder-digest (:builder-digest handoff)
       :cur-ns (atom "user")
       :forms (atom {})          ; ns → [form source digest …], the session's evaluated sequence
       :report (atom [])})))

(defn handoff-from-env
  "the handoff's defaults from the environment: VS_ENGINE_B, VS_BUILD_CAS (else build-cas's default root beside the
   session cache), VS_BUILD_REMOTE"
  [builder-digest]
  {:on (= (env "VS_ENGINE_B") "1")
   :cas-root (cas/default-root)
   :remote (env "VS_BUILD_REMOTE")
   :builder-digest builder-digest})

(defn- ns-form [payload]
  (let [t (str/trim payload)] (when (str/starts-with? t "(ns ") (gen/parse-ns t))))

(defn- unit-digest [h ns]
  (bk/unit-digest {:unit :ns :sister :vs :records [] :srcs (get @(:forms h) ns)}))

(defn- ordered-digest
  "the digest of the ordered form sequence (unit-digest sorts its members; a session's state is ordered)"
  [h ns]
  (bk/canonical-digest {:ns ns :forms (get @(:forms h) ns) :unit (unit-digest h ns)}))

(defn- action-map
  "the §3.3 action map of a planned entry — the engine's key-inputs (dependency unit digests, :sister, :unit) with the
   rule, the tool (the builder image), the command, and the unit's OWN digest folded into :inputs (key-inputs leaves
   it on the unit in the graph; bk/action-key hashes only the §3.3 fields — drift D3)"
  [h g a]
  (let [ki (:key-inputs a)]
    {:rule rule :tool {:id "valuescript-builder" :digest (:builder-digest h)}
     :cmd ["session" "eval"] :env {}
     :inputs (conj (mapv str (:inputs ki)) (str (get-in g [:units (:unit a) :digest])))
     :sister (:sister ki) :unit (:unit ki) :grant nil}))

(defn plan!
  "one eval batch handed to the engine (§3.4 steps 1–3): the request's namespace and its new source digest -> the
   planned actions, each with its key, or [] for a request that changes no form (stat, dump, quit, and a bare
   `(ns x)` that only switches back into a namespace this session has already evaluated — it defines nothing)"
  [h op payload]
  (if-not (contains? #{"eval" "load"} op)
    []
    (let [parsed (when (= op "eval") (ns-form payload))
          switch? (and parsed (contains? @(:forms h) (str (:name parsed)))
                       (= (str/trim payload) (str "(ns " (:name parsed) ")")))
          _ (when parsed (reset! (:cur-ns h) (str (:name parsed))))
          ns @(:cur-ns h)]
      (if switch?
        []
        (let [_ (swap! (:forms h) update ns (fn [v] (conj (or v []) (cas/digest payload))))
              seen (set (keys @(:forms h)))]
          (swap! (:engine h)
                 (fn [g]
                   (let [g (eng/add-unit g ns :ns)
                         g (assoc-in g [:units ns :label] ns)]
                     (reduce (fn [g r] (let [r (str r)] (if (contains? seen r) (eng/add-dep g ns r) g)))
                             g (when parsed (:requires parsed))))))
          (let [r (eng/edit @(:engine h) [ns] {(str "session:" ns) (ordered-digest h ns)} {ns (ordered-digest h ns)})
                g (:graph r)]
            (reset! (:engine h) g)
            ;; the edited unit executes on this request; its dependents in the session are re-keyed (their inputs moved)
            (mapv (fn [a] (let [am (action-map h g a)] (assoc a :action am :key (bk/action-key am) :self? (= (:unit a) ns))))
                  (:actions (:plan r)))))))))

(defn- lookup
  "[tier manifest] from the first tier whose action cache holds key k, promoted into the writable tiers before it
   (build-cas's stack-get does this for blobs; there is no manifest stack — drift D5), or nil"
  [h k]
  (loop [ts (:tiers h) seen []]
    (when (seq ts)
      (let [t (first ts) m (try (cas/get-manifest t k) (catch Exception _ nil))]
        (if (nil? m)
          (recur (rest ts) (conj seen t))
          (do (doseq [w seen] (when-not (:read-only w) (cas/put-manifest! w m)))
              [(:tier t) m]))))))

(defn- blank-field [row k]
  (let [f (str/split row #" ")] (if (> (count f) k) (str/join " " (assoc f k "_")) row)))

(defn output-bytes
  "the action's output: the request's rows a line, less the clock's fields (T rows dropped, V field 7 and D field 6 `_`)"
  [rows]
  (apply str (keep (fn [r] (cond (str/starts-with? r "T ") nil
                                 (str/starts-with? r "V ") (str (blank-field r 6) "\n")
                                 (str/starts-with? r "D ") (str (blank-field r 5) "\n")
                                 :else (str r "\n")))
                   rows)))

(defn lookups
  "each planned action looked up before the request is sent: [[action [tier manifest]|nil] …]"
  [h actions]
  (mapv (fn [a] [a (lookup h (:key a))]) actions))

(defn done!
  "the request answered: each action's outcome recorded — a miss is :built (its output and log into tiers 1 and 2), a
   hit is :hit at its tier, checked against the session's answer (a different answer is :diverged, never hidden) —
   and appended to the engine's log; the report lines, one an action"
  [h looked rows ms]
  (let [out (output-bytes rows) log (apply str (map (fn [r] (str r "\n")) rows)) od (cas/digest out)]
    (mapv (fn [[a hit]]
            (let [[tier m] hit
                  ;; a dependent re-keyed by the edit is not re-sent (the session links it through its vars): output ""
                  out (if (:self? a) out "")
                  od (if (:self? a) od (cas/digest ""))
                  outcome (cond (nil? hit) :built
                                (= od (:digest (get (:outputs m) "rows"))) :hit
                                :else :diverged)
                  _ (when (nil? hit)
                      (doseq [t [(:t1 h) (:t2 h)]] (cas/record-action! t (:action a) 0 log {"rows" out})))
                  _ (when (and hit (not= tier 1)) (cas/record-action! (:t1 h) (:action a) 0 log {"rows" out}))
                  tier (or tier 1)
                  _ (swap! (:engine h) eng/append-log (:label a) (:key a) tier outcome ms)
                  line (str "ACT " (pr-str {:label (:label a) :key (subs (:key a) 0 12) :tier tier :outcome outcome :ms ms}))]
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
