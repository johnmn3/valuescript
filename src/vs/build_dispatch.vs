(ns vs.build-dispatch
  "Wave 6 PREP, second track — W6-B host-Bazel dispatch route
   (IMPL-PLAN §2.1, §5 Wave 6 row W6-B): session → CLI/BEP →
   notifications in the session channel (building / cached / failed + log).

   This namespace is pure. It does not run Bazel (Bazel never runs on
   this box). bazel-command builds the CLI invocation; parse-bep and
   notifications map a --build_event_json_file stream to session
   notifications; dispatch-plan ties the route together and hands
   successful outputs to an Installer (W6-A's interface; reload-installer is W6-A's
   vs.build-install behind it). THE DISPATCH (§2.1, one file): dispatch-action cases on route-of —
   :host, this route; :guest, the in-guest endive route with the tool-world check (run-action, W6-C,
   folded in from vs.build-guest) — and engine-routes hands it to vs.build-engine/run-plan (§3.4 step 4).
   The in-guest route reads vs.host / vs.host.roots (not pure in that sense: it binds vs.cap/*roots*
   around a tool body and restores it)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.cap :as cap]
            [vs.host :as host]
            [vs.host.roots :as roots]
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

;; Bazel 8 (build_event_stream.proto under proto3 JSON; the real J captures test/vs/fixtures/bep/real-*.jsonl): no
;; "strategy" field. ActionExecuted.strategy_details is a list of Any, by default tools.protos.SpawnExec with "runner"
;; (e.g. "linux-sandbox", "disk cache hit") and "cacheHit". stderr / stdout are File messages {name uri}. A failure
;; carries "failureDetail" {message}. #7 port of claude/bazel-w6b-bep-rehearsal 36fa7643b5 (Coordinator 3:11 PM ET).

(defn- strategy-details [action]
  (let [sd (get action "strategyDetails")] (if (sequential? sd) sd [])))

(defn- action-strategy
  "the action's strategy: the old \"strategy\" field, else the first strategyDetails runner, else \"\""
  [action]
  (or (get action "strategy")
      (some (fn [d] (get d "runner")) (strategy-details action))
      ""))

(defn- cache-hit?
  "true when the action was served from a cache: a cache-hit strategy, or a strategyDetails entry with cacheHit true"
  [action]
  (or (cache-strategy? (action-strategy action))
      (boolean (some (fn [d] (true? (get d "cacheHit"))) (strategy-details action)))))

(defn- file-uri-path
  "a BEP File message as a path: its file:// uri's path, else its uri, else its name"
  [x]
  (let [u (get x "uri")]
    (cond (and (string? u) (str/starts-with? u "file://")) (subs u (count "file://"))
          u u
          :else (get x "name"))))

(defn- file-contents [x]
  (cond
    (nil? x) nil
    (string? x) x
    (map? x) (or (get x "contents") (get x "path") (file-uri-path x) "")
    :else (str x)))

(defn- failure-message [m] (get-in m ["failureDetail" "message"]))

(defn- action-log [action progress]
  (let [parts (filter (fn [s] (and s (pos? (count s))))
                      [(file-contents (get action "stderr"))
                       (file-contents (get action "stdout"))
                       (failure-message action)
                       (when progress (get progress "stderr"))
                       (when progress (get progress "stdout"))])]
    (str/join "\n" parts)))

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
                strategy (action-strategy action)
                label (or (action-label action) (get-in (ev-get ev :id) ["actionCompleted" "label"]))
                mnemonic (get action "type")
                log (let [own (action-log action progress)]
                      (if (pos? (count own)) own plog))
                kind (cond
                       (not (true? success)) :failed   ; proto3 JSON omits success=false
                       (cache-hit? action) :cached
                       :else :building)
                n (note kind ev {:label label
                                 :mnemonic mnemonic
                                 :strategy strategy
                                 :log log
                                 :success (true? success)})]   ; a failed action is false, never nil (proto3 JSON omits the key)
            (recur (rest evs) "" (conj out n)))

          (and completed (not (true? (get completed "success"))))
          (let [id (ev-get ev :id)
                label (or (get-in id ["targetCompleted" "label"])
                          (get-in id ["targetCompleted" :label]))
                n (note :failed ev {:label label
                                    :log (str/join "\n" (filter (fn [s] (and s (pos? (count s))))
                                                             [plog (failure-message completed)]))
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
   --build_event_json_file, --build_event_publish_all_actions=true (without it Bazel's BEP carries no event for a
   successful action, so a cache miss would install nothing) and --color=no. opts keys:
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
                           [cmd (str "--build_event_json_file=" bep) "--build_event_publish_all_actions=true" "--color=no"]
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

(defn output-path
  "a BEP output entry as a path string. Bazel's real stream carries a File {\"name\" \"uri\"} (build_event_stream.proto
   ActionExecuted.primary_output, field 6) whose uri is file://<abs path>; the id's actionCompleted.primaryOutput is a
   plain exec-root path. A file:// uri becomes its path; a File map gives its uri's path, else its name; nil stays nil."
  [x]
  (let [strip (fn [s] (if (and (string? s) (str/starts-with? s "file://")) (subs s (count "file://")) s))]
    (cond (nil? x) nil
          (string? x) (strip x)
          (map? x) (strip (or (get x "uri") (get x :uri) (get x "name") (get x :name)))
          :else (str x))))

(defn- outputs-of
  "Collect primaryOutput paths from :building or :cached notifications."
  [notes]
  (vec (filter (fn [p] p)
               (map (fn [n]
                      (let [ev (:event n)
                            action (action-of ev)
                            id (when ev (ev-get ev :id))]
                        (output-path (or (and action (get action "primaryOutput"))
                                         (get-in id ["actionCompleted" "primaryOutput"])))))
                    (filter (fn [n]
                              (or (= :building (:kind n))
                                  (= :cached (:kind n))))
                            notes)))))

(defn build-finished
  "the stream's buildFinished verdict, nil when the stream has none: {:success :exit-name :exit-code}. Bazel prints BEP
   JSON with proto3 defaults omitted, so a missing overallSuccess is false and a missing exitCode.code is 0; success
   needs exit code 0 with name SUCCESS (or no name), or overallSuccess true when no exitCode is present."
  [events]
  (when-let [f (some (fn [ev] (when (get (ev-get ev :id) "buildFinished") (or (finished-of ev) {}))) events)]
    (let [ec (get f "exitCode")
          nm (when ec (get ec "name"))
          code (if ec (or (get ec "code") 0) (if (true? (get f "overallSuccess")) 0 1))
          ok (if ec (and (= 0 code) (or (nil? nm) (= "SUCCESS" nm))) (true? (get f "overallSuccess")))]
      {:success ok :exit-name (or nm (if ok "SUCCESS" "FAILURE")) :exit-code code})))

(defn bep-verdict
  "the gate verdict over a host-Bazel build: {:ok :reason}. FAIL when the recorded Bazel exit (an integer, nil when not
   recorded) is nonzero, when the stream has no buildFinished event (truncated or not a build), when buildFinished is
   not SUCCESS, or when any action or target completion failed. :reason names the first failing condition."
  [events exit]
  (let [bf (build-finished events)
        failed (first (filter (fn [n] (= :failed (:kind n))) (notifications events)))]
    (cond
      (and (some? exit) (not= 0 exit)) {:ok false :reason (str "recorded Bazel exit " exit " (must be 0)")}
      (nil? bf) {:ok false :reason "BEP stream has no buildFinished event"}
      (not (:success bf)) {:ok false :reason (str "buildFinished " (:exit-name bf) " (exit code " (:exit-code bf) ")")}
      failed {:ok false :reason (str "failed " (or (:mnemonic failed) "target") " " (:label failed))}
      :else {:ok true :reason (str "buildFinished " (:exit-name bf) (if (some? exit) (str ", recorded exit " exit) ""))})))

(defn dispatch-plan
  "Pure route: given opts (bazel-command opts + :session, :installer,
   :bep-text or :events), build the CLI, parse BEP, emit notifications
   on the session channel, and on overall success with no :failed notes
   hand outputs to the installer. Returns {:command :notifications
   :installed :ok}."
  [opts]
  (let [cmd (bazel-command opts)
        evs (or (:events opts) (parse-bep (or (:bep-text opts) "")))
        notes0 (notifications evs)
        bf (build-finished evs)
        ;; a stream whose buildFinished is not SUCCESS is a failed build even when no action or target event says so
        notes (if (and bf (not (:success bf)) (not (some (fn [n] (= :failed (:kind n))) notes0)))
                (conj notes0 {:kind :failed :label (or (:label (first notes0)) (first (:targets opts)))
                              :log (str "buildFinished " (:exit-name bf) " (exit code " (:exit-code bf) ")") :success false})
                notes0)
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
     :build-finished bf
     :ok (not failed)}))

;; ── the in-guest route (§2.1 'in-guest endive route with tool-world check'; §3.6; W6-C, folded from vs.build-guest) ──
;; ROUTE. An in-guest action is {:label :key :tool {:id :world} :grant :run}: :world the tool's declared world (vs.host
;; families or registry capability names), :grant the action's own grant (§3.6: compile actions read inputs / write
;; outputs only, §6.1 grant EDN), :run the tool body (fn [roots inputs] → outputs), executed in-process. CHECKS, in
;; order, all before the body runs: 1. session — the tool's world against the SESSION grant (vs.host.roots/check-world!
;; with the session's Roots bound as vs.cap/*roots*); 2. grant — the action's grant may not widen the session's;
;; 3. instance — check-world! against the tool instance's own Roots (from the action grant) at instance start. A
;; refusal produces the §3.6 explanation and takes the host route. STAND-IN: no in-guest Basilisp on this box; the
;; tests use a pure stand-in body under the real route, checks and refusal text.

(def host-route-suffix " — dispatching to host Bazel")

(defn- package-of
  "the registry package of capability name c (\"wasi:sockets/tcp\" → \"wasi:sockets\"); c itself when unregistered"
  [c]
  (or (:package (get cap/capabilities c)) c))

(defn session-roots
  "the session's Roots, built from its grant (§6.1 EDN) on the WASI carriers"
  [grant]
  (roots/roots-from-grant (or grant {}) :wasi))

(defn host-ops
  "the vs.host families (VS_HOST_OPS names) a Roots record serves: a family is served iff every capability its
   alias names is granted. Sorted, so the announcement is grant-derived and deterministic (§2.3 convergence)."
  [r]
  ;; converged: the one derivation is vs.host/grant-ops (the launch announcement), not a copy here
  (host/grant-ops r))

(defn- with-roots
  "(f) with r as the root binding of vs.cap/*roots*, the previous binding restored after"
  [r f]
  (let [prev cap/*roots*]
    (roots/bind-roots! r)
    (try (f) (finally (roots/bind-roots! prev)))))

(defn refusal-explanation
  "the §3.6 explanation for a refused in-guest action. who is \"its tool\" or \"its action grant\"; needed is the
   missing capability name; have is the session's granted set. When the session holds nothing of the capability's
   package the text is the plan's, verbatim: 'this action can't run in-guest: its tool needs wasi:sockets, session
   grant has none — dispatching to host Bazel'."
  [who needed have]
  (let [pkg  (package-of needed)
        same (sort (filter (fn [c] (= pkg (package-of c))) have))]
    (if (empty? same)
      (str "this action can't run in-guest: " who " needs " pkg ", session grant has none" host-route-suffix)
      (str "this action can't run in-guest: " who " needs " needed ", session grant has only "
           (str/join ", " same) host-route-suffix))))

(defn tool-world
  "the action's tool's declared world as a set"
  [action]
  (set (or (get-in action [:tool :world]) #{})))

(defn- world-check
  "check-world! of required against Roots r. {:ok true :granted set} or, on a missing grant,
   {:ok false :capability c :check-world msg :granted set}. Any other throw propagates."
  [r required]
  (try
    {:ok true :granted (with-roots r (fn [] (roots/check-world! required (host-ops r))))}
    (catch :default e
      (let [d (ex-data e)]
        (if (= "missing-grant" (:code d))
          {:ok false :capability (:capability d) :check-world (ex-message e) :granted (:granted d)}
          (throw e))))))

(defn check-action
  "the session and grant checks (1 and 2) for action under the session's Roots sroots.
   {:ok true :granted set} or {:ok false :stage :session|:grant :capability c :explanation s …}"
  [sroots action]
  (let [w (world-check sroots (tool-world action))]
    (if (not (:ok w))
      (assoc w :stage :session :explanation (refusal-explanation "its tool" (:capability w) (:granted w)))
      (let [have  (:granted w)
            asked (roots/granted-caps (session-roots (:grant action)))
            wide  (into (sorted-set) (remove have asked))]
        (if (empty? wide)
          w
          (let [c (first wide)]
            {:ok false :stage :grant :capability c :granted have
             :explanation (refusal-explanation "its action grant" c have)}))))))

(defn- refuse
  "the host route for a refused action: (host-dispatch action inputs refusal) when given, else an ex-info
   carrying the explanation and the capability (code \"grant-refusal\")"
  [action inputs refusal host-dispatch]
  (if host-dispatch
    {:route :host :label (:label action) :stage (:stage refusal) :capability (:capability refusal)
     :explanation (:explanation refusal) :result (host-dispatch action inputs refusal)}
    (throw (ex-info (:explanation refusal)
                    {:code "grant-refusal" :label (:label action) :stage (:stage refusal)
                     :capability (:capability refusal) :explanation (:explanation refusal)}))))

(defn run-action
  "run action in-guest under session-grant, or take the host route. opts {:host-dispatch (fn [action inputs refusal])}.
   In-guest: {:route :guest :label :outputs :granted :host-ops :log-row}; :log-row is the §3.4 action-log row
   {:label :key :tier 1 :outcome :built :ms 0 :route :guest}. Refused: see refuse. A tool whose world its action
   grant does not cover throws at instance start (code \"world-mismatch\", :stage :instance) — the body never runs."
  ([session-grant action inputs] (run-action session-grant action inputs {}))
  ([session-grant action inputs opts]
   (let [sroots (session-roots session-grant)
         c      (check-action sroots action)]
     (if (not (:ok c))
       (refuse action inputs c (:host-dispatch opts))
       (let [troots (session-roots (:grant action))
             inst   (world-check troots (tool-world action))]
         (when-not (:ok inst)
           (throw (ex-info (str "tool " (pr-str (get-in action [:tool :id])) " world mismatch at instance start: "
                                (:check-world inst))
                           {:code "world-mismatch" :stage :instance :label (:label action)
                            :capability (:capability inst)})))
         (let [run (:run action)
               out (with-roots troots (fn [] (run troots inputs)))]
           {:route :guest
            :label (:label action)
            :outputs out
            :granted (:granted c)
            :host-ops (host-ops troots)
            :log-row {:label (:label action) :key (:key action) :tier 1 :outcome :built :ms 0 :route :guest}}))))))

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

;; ── THE dispatch (§2.1: one file, every route a case of it) ─────────────────────────────────────────────────────
(def routes
  "the dispatch's routes (§2.1): :guest — the in-guest endive route with the tool-world check (W6-C); :host — the
   host-Bazel client, CLI + BEP (W6-B). (The REAPI cache-only route is a later case; engine B's CAS lookup comes first.)"
  #{:guest :host})

(defn route-of
  "the route a plan entry takes: :guest when opts' :guest-actions holds an action for its label, else :host"
  [opts entry]
  (if (contains? (or (:guest-actions opts) {}) (:label entry)) :guest :host))

(defn- host-route
  "the host-Bazel case: dispatch-plan on the entry's label; a :failed note throws (engine B renders §3.4's failure
   shape)"
  [opts ch entry]
  (let [r (dispatch-plan (merge (dissoc opts :guest-actions :session-grant :inputs :bep-for :installer)
                                {:targets [(str (:label entry))] :key (:key entry) :session ch
                                 :installer (recording-installer)
                                 :bep-text (if-let [f (:bep-for opts)] (f entry) "")}))]
    (when-not (:ok r)
      (throw (ex-info (str "host Bazel dispatch failed: " (:label entry))
                      {:tier 3 :log-tail (str/join "\n" (keep :log (filter (fn [n] (= :failed (:kind n))) (:notifications r))))})))
    {:outcome :built :tier 3 :route :host :outputs (:outputs (:installed r)) :command (:command r)}))

(defn- guest-route
  "the in-guest case: run-action under :session-grant; a refusal emits its §3.6 explanation on the session channel
   and falls back to the host case"
  [opts ch entry]
  (let [a (get (:guest-actions opts) (:label entry))
        r (run-action (:session-grant opts) (assoc a :key (:key entry))
                      (when-let [f (:inputs opts)] (f entry))
                      {:host-dispatch (fn [_ _ refusal]
                                        (emit-notification! ch {:kind :refused :label (:label entry)
                                                                :capability (:capability refusal)
                                                                :log (:explanation refusal)})
                                        (host-route opts ch entry))})]
    (if (= :guest (:route r))
      {:outcome :built :tier 1 :route :guest :outputs (:outputs r)}
      (:result r))))

(defn dispatch-action
  "ONE plan entry through the dispatch: its route (route-of) decides the case. ch: the session channel"
  [opts ch entry]
  (case (route-of opts entry)
    :guest (guest-route opts ch entry)
    :host (host-route opts ch entry)))

(defn engine-routes
  "the routes vs.build-engine/run-plan takes (§3.4 step 4): :execute is dispatch-action, :install! the Installer.
   opts:
     :guest-actions {label action}  in-guest actions (the in-guest route's shape); an entry whose label is here runs
                                    in-guest under :session-grant — a refused one takes the host route, its §3.6
                                    explanation emitted on the session channel first
     :session-grant                 the session's grant (§6.1 EDN)
     :inputs                        (fn [entry] inputs) for an in-guest body (default: nil)
     :bep-for                       (fn [entry] BEP JSON text) — the host Bazel route's event stream (Bazel never
                                    runs on this box; the session supplies it)
     :session                       SessionChannel (default atom-channel)
     :installer                     Installer (default recording-installer) — install! hands it {:label :unit :key :outputs :tier}
     plus bazel-command opts (:bazel :output-base …) for the host route."
  [opts]
  (let [ch (or (:session opts) (atom-channel))
        inst (or (:installer opts) (recording-installer))]
    {:execute (fn [entry] (dispatch-action opts ch entry))
     :install! (fn [entry outputs tier]
                 (install-artifact! inst {:label (:label entry) :unit (:unit entry) :key (:key entry) :outputs outputs :tier tier}))}))
