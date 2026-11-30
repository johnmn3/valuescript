(ns vs.build-guest
  "vs.build-guest — engine B's in-guest action route with the tool-world check against the session grant
   (Bazel build-out IMPL-PLAN §5 Wave 6 row W6-C, §3.6 'Tools are targets with caps', §3.4 step 4;
   wasi-capability-mapping IMPL-PLAN §6.3 / §8.2). Wave 6 PREP: no wave gate is claimed here.

   ROUTE. An in-guest action is {:label :key :tool {:id :world} :grant :run}. :world is the tool's declared
   world — vs.host family keywords (:fs :net :fetch …) or registry capability names. :grant is the action's own
   grant (§3.6: compile actions get read-inputs / write-outputs only), in the §6.1 grant EDN shape. :run is the
   tool body, (fn [roots inputs] → outputs), executed in-process.

   CHECKS, in order, all before the tool body runs:
   1. session check — the tool's world against the SESSION grant, through vs.host.roots/check-world! with the
      session's Roots bound as vs.cap/*roots*. Refusal: the §3.6 explanation, then the host route.
   2. grant check — the action's grant may not widen the session's: every capability the action's grant confers
      must be in the session's granted set. Refusal: same shape, naming the capability.
   3. instance check — the tool instance's Roots are built from the ACTION grant and check-world! runs against
      them at instance start, so a tool whose world its own action grant does not cover fails at startup, naming
      the capability, instead of per-op inside the body.

   PATH. Plan §2.1 places the in-guest route inside src/vs/build_dispatch.vs (vs.build-dispatch) beside the
   host-Bazel route that is W6-B's. This PREP keeps the in-guest route in its own namespace so the two lanes
   do not edit one file; folding it into vs.build-dispatch is a stream-1 landing decision, banked as drift.

   STAND-IN. The plan's gate names the miniature's Python leg compiled by Basilisp in-process. No in-guest
   Basilisp runs on this box; the tests use a pure stand-in compile body under the same route. The route,
   the checks and the refusal text are the real ones."
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.host.roots :as roots]))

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
  (let [have (roots/granted-caps r)]
    (vec (sort (map name (filter (fn [fam] (every? have (get roots/family-aliases fam)))
                                 (keys roots/family-aliases)))))))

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
