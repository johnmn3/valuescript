(ns vs.build-dispatch
  "Wave 6 PREP, second track — W6-B host-Bazel dispatch route
   (IMPL-PLAN §2.1, §5 Wave 6 row W6-B): session → CLI/BEP →
   notifications in the session channel (building / cached / failed + log).

   This namespace is pure. It does not run Bazel (Bazel never runs on
   this box). bazel-command builds the CLI invocation; parse-bep and
   notifications map a --build_event_json_file stream to session
   notifications; dispatch-plan ties the route together and hands
   successful outputs to an Installer (W6-A's interface; reload-installer is W6-A's
   vs.build-install behind it). engine-routes (W6 convergence, §3.4 step 4) wires this route and
   vs.build-guest's in-guest route behind vs.build-engine/run-plan."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.build-guest :as bg]
            [vs.build-install :as bi]))

;; ── BEP JSON stream ─────────────────────────────────────────────────

(defn parse-bep
  "Parse a Bazel --build_event_json_file stream: one JSON object per
   line (NDJSON). Blank lines are skipped. Returns a vector of events,
   each a map with string keys as vs.cljs.json/read-str produces."
  [text]
  (let [lines (str/split (or text "") #"\n")]
    (vec (filter (fn [ev] ev)
                 (map (fn [l]
                        (let [s (str/trim l)]
                          (when (and (pos? (count s)) (not (str/starts-with? s "#")))
                            (json/read-str s))))
                      lines)))))

(defn- ev-get
  "get a key from an event map (string keys)"
  [ev k]
  (get ev (name k)))

(defn- action-of [ev] (ev-get ev :action))
(defn- progress-of [ev] (ev-get ev :progress))
(defn- completed-of [ev] (ev-get ev :completed))
(defn- finished-of [ev] (ev-get ev :finished))
(defn- started-of [ev] (ev-get ev :started))

(defn- action-label [action]
  (or (get action "label")
      (let [id (get action "id")] id)
      nil))

(defn- cache-strategy?
  "true when the action's strategy is a cache hit (remote or disk/memory)."
  [strategy]
  (let [s (or strategy "")]
    (or (str/includes? s "cache hit")
        (str/includes? s "disk-cache")
        (str/includes? s "disk cache")
        (str/includes? s "memory-cache")
        (str/includes? s "memory cache"))))

(defn- file-contents [x]
  (cond
    (nil? x) nil
    (string? x) x
    (map? x) (or (get x "contents") (get x "path") "")
    :else (str x)))

(defn- action-log [action progress]
  (let [parts (filter (fn [s] (and s (pos? (count s))))
                      [(file-contents (get action "stderr"))
                       (file-contents (get action "stdout"))
                       (when progress (get progress "stderr"))
                       (when progress (get progress "stdout"))])]
    (str/join "" parts)))

(defn- note
  [kind ev extra]
  (merge {:kind kind :event ev} extra))

(defn notifications
  "Map a parsed BEP event vector to session notifications:
   {:kind :building|:cached|:failed, :label, :mnemonic, :strategy, :log}.
   A cache-miss (or locally executed) successful action is :building;
   a cache-hit strategy is :cached; a failed action or failed target
   completion is :failed with :log. Progress stderr/stdout is kept as
   :log on the next action note when the action itself has none, and
   is also emitted as a :building note when it arrives first."
  [events]
  (loop [evs events pending-log "" out []]
    (if (empty? evs)
      out
      (let [ev (first evs)
            action (action-of ev)
            progress (progress-of ev)
            completed (completed-of ev)
            started (started-of ev)
            plog (if progress
                   (str pending-log
                        (or (get progress "stderr") "")
                        (or (get progress "stdout") ""))
                   pending-log)]
        (cond
          action
          (let [success (get action "success")
                strategy (or (get action "strategy") "")
                label (action-label action)
                mnemonic (get action "type")
                log (let [own (action-log action progress)]
                      (if (pos? (count own)) own plog))
                kind (cond
                       (false? success) :failed
                       (cache-strategy? strategy) :cached
                       :else :building)
                n (note kind ev {:label label
                                 :mnemonic mnemonic
                                 :strategy strategy
                                 :log log
                                 :success success})]
            (recur (rest evs) "" (conj out n)))

          (and completed (false? (get completed "success")))
          (let [id (ev-get ev :id)
                label (or (get-in id ["targetCompleted" "label"])
                          (get-in id ["targetCompleted" :label]))
                n (note :failed ev {:label label
                                    :log plog
                                    :success false})]
            (recur (rest evs) "" (conj out n)))

          (and progress (pos? (count plog)))
          (recur (rest evs) plog out)

          started
          (recur (rest evs) pending-log out)

          :else
          (recur (rest evs) pending-log out))))))

;; ── CLI command builder (pure) ──────────────────────────────────────

(defn bazel-command
  "Build the bazel CLI argv for a host dispatch. Pure. Always includes
   --build_event_json_file and --color=no. opts keys:
   :bazel, :command, :targets (seq of labels), :bep-file,
   :output-base, :startup-args, :extra-args."
  [opts]
  (let [bazel (or (:bazel opts) "bazel")
        cmd (or (:command opts) "build")
        bep (or (:bep-file opts) "bep.json")
        startup (or (:startup-args opts) [])
        extra (or (:extra-args opts) [])
        targets (vec (or (:targets opts) []))
        ob (:output-base opts)
        start (vec (concat [bazel]
                           (if ob [(str "--output_base=" ob)] [])
                           startup
                           [cmd (str "--build_event_json_file=" bep) "--color=no"]
                           extra
                           targets))]
    start))

;; ── session channel + W6-A install hand-off ─────────────────────────

(defprotocol SessionChannel
  "The session's report channel (IMPL-PLAN §2.3 / W6-B)."
  (emit-notification! [ch note]))

(defprotocol Installer
  "W6-A hand-off. W6-A's build_install.vs will satisfy this; PREP
   stubs it. spec is {:label :outputs :key}."
  (install-artifact! [inst spec]))

(deftype AtomChannel [handle]
  SessionChannel
  (emit-notification! [ch note]
    (swap! (:notes handle) conj note)
    note))

(deftype RecordingInstaller [handle]
  Installer
  (install-artifact! [inst spec]
    (swap! (:installed handle) conj spec)
    spec))

(defn atom-channel
  "a SessionChannel that appends notes to an atom (vector)"
  ([] (atom-channel (atom [])))
  ([notes] (AtomChannel. {:notes notes})))

(defn recording-installer
  "an Installer stub that records install-artifact! calls"
  ([] (recording-installer (atom [])))
  ([installed] (RecordingInstaller. {:installed installed})))

(defn channel-notes [ch] @(:notes (.-handle ch)))
(defn installer-log [inst] @(:installed (.-handle inst)))

(defn- outputs-of
  "Collect primaryOutput paths from :building or :cached notifications."
  [notes]
  (vec (filter (fn [p] p)
               (map (fn [n]
                      (let [ev (:event n)
                            action (action-of ev)
                            id (when ev (ev-get ev :id))]
                        (or (and action (get action "primaryOutput"))
                            (get-in id ["actionCompleted" "primaryOutput"]))))
                    (filter (fn [n]
                              (or (= :building (:kind n))
                                  (= :cached (:kind n))))
                            notes)))))

(defn dispatch-plan
  "Pure route: given opts (bazel-command opts + :session, :installer,
   :bep-text or :events), build the CLI, parse BEP, emit notifications
   on the session channel, and on overall success with no :failed notes
   hand outputs to the installer. Returns {:command :notifications
   :installed :ok}."
  [opts]
  (let [cmd (bazel-command opts)
        evs (or (:events opts) (parse-bep (or (:bep-text opts) "")))
        notes (notifications evs)
        ch (or (:session opts) (atom-channel))
        inst (or (:installer opts) (recording-installer))
        failed (seq (filter (fn [n] (= :failed (:kind n))) notes))
        _ (doseq [n notes] (emit-notification! ch n))
        outs (outputs-of notes)
        installed (when (and (not failed) (seq outs))
                    (let [spec {:label (or (:label (first notes))
                                           (first (:targets opts)))
                                :outputs outs
                                :key (:key opts)}]
                      (install-artifact! inst spec)
                      spec))]
    {:command cmd
     :notifications notes
     :installed installed
     :ok (not failed)}))

;; ── W6 convergence: W6-A behind the Installer, and engine B's routes (§3.4 step 4) ───────────────────────────────
(deftype ReloadInstaller [handle]
  Installer
  (install-artifact! [inst spec]
    ;; W6-A satisfies W6-B's hand-off: the installed unit's dependents become reload-pending (vs.build-install)
    (let [u (or (:unit spec) (:label spec))
          {st :state g :graph rl :reload} (bi/install @(:state handle) @(:graph handle) [u] (or (:digests spec) {}))]
      (reset! (:state handle) st)
      (reset! (:graph handle) g)
      (swap! (:installed handle) conj (assoc spec :reload rl))
      (assoc spec :reload rl))))

(defn reload-installer
  "an Installer backed by vs.build-install over the engine graph g (W6-A): each install-artifact! of {:unit|:label
   :outputs :key [:digests]} runs vs.build-install/install, leaving the unit's dependents reload-pending under the
   :reload policy (DP-3: :wait-crossing default). Read back with reload-state, reload-installed."
  [g]
  (ReloadInstaller. {:state (atom (bi/empty-state)) :graph (atom g) :installed (atom [])}))

(defn reload-state [inst] @(:state (.-handle inst)))
(defn reload-installed [inst] @(:installed (.-handle inst)))

(defn engine-routes
  "the routes vs.build-engine/run-plan takes (§3.4 step 4), wiring the two Wave 6 routes behind engine B. opts:
     :guest-actions {label action}  in-guest actions (vs.build-guest's shape); an entry whose label is here runs
                                    in-guest under :session-grant — a refused one takes the host route, its §3.6
                                    explanation emitted on the session channel first
     :session-grant                 the session's grant (§6.1 EDN)
     :inputs                        (fn [entry] inputs) for an in-guest body (default: nil)
     :bep-for                       (fn [entry] BEP JSON text) — the host Bazel route's event stream (Bazel never
                                    runs on this box; the session supplies it)
     :session                       SessionChannel (default atom-channel)
     :installer                     Installer (default recording-installer) — install! hands it {:label :unit :key :outputs :tier}
     plus bazel-command opts (:bazel :output-base …) for the host route.
   Host route: dispatch-plan on the entry's label; a :failed note throws (the engine renders §3.4's failure shape)."
  [opts]
  (let [ch (or (:session opts) (atom-channel))
        inst (or (:installer opts) (recording-installer))
        host-run (fn [entry]
                   (let [r (dispatch-plan (merge (dissoc opts :guest-actions :session-grant :inputs :bep-for :installer)
                                                 {:targets [(str (:label entry))] :key (:key entry) :session ch
                                                  :installer (recording-installer)
                                                  :bep-text (if-let [f (:bep-for opts)] (f entry) "")}))]
                     (when-not (:ok r)
                       (throw (ex-info (str "host Bazel dispatch failed: " (:label entry))
                                       {:tier 3 :log-tail (str/join "\n" (keep :log (filter (fn [n] (= :failed (:kind n))) (:notifications r))))})))
                     {:outcome :built :tier 3 :route :host :outputs (:outputs (:installed r)) :command (:command r)}))]
    {:execute (fn [entry]
                (if-let [a (get (:guest-actions opts) (:label entry))]
                  (let [r (bg/run-action (:session-grant opts) (assoc a :key (:key entry))
                                         (when-let [f (:inputs opts)] (f entry))
                                         {:host-dispatch (fn [_ _ refusal]
                                                           (emit-notification! ch {:kind :refused :label (:label entry)
                                                                                   :capability (:capability refusal)
                                                                                   :log (:explanation refusal)})
                                                           (host-run entry))})]
                    (if (= :guest (:route r))
                      {:outcome :built :tier 1 :route :guest :outputs (:outputs r)}
                      (:result r)))
                  (host-run entry)))
     :install! (fn [entry outputs tier]
                 (install-artifact! inst {:label (:label entry) :unit (:unit entry) :key (:key entry) :outputs outputs :tier tier}))}))
