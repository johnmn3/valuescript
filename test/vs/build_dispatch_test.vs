(ns build-dispatch-test
  ;; vs-test-timeout: 300
  "Wave 6 PREP, second track — W6-B BEP parser, session notifications,
   and the pure bazel CLI command builder. Fixtures under
   test/vs/fixtures/bep/ cover cache-miss, cache-hit, and failure."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.build-dispatch :as d]))

(defn- slurp-fixture [name]
  (let [paths [(str "test/vs/fixtures/bep/" name)
               (str "vs/fixtures/bep/" name)]
        s (loop [ps paths]
            (if (empty? ps)
              nil
              (let [t (try (slurp (first ps)) (catch :default _ nil))]
                (if t t (recur (rest ps))))))]
    (when (nil? s)
      (throw (ex-info (str "bep fixture not found: " name) {:name name})))
    s))

(defn- kinds [notes] (mapv :kind notes))

(deftest parse-bep-reads-ndjson
  (let [evs (d/parse-bep (slurp-fixture "cache-miss.jsonl"))]
    (is (= 5 (count evs)))
    (is (map? (get evs 0)))
    (is (map? (get (get evs 0) "started")))
    (is (= "build" (get (get (get evs 0) "started") "command")))
    (is (map? (get (get evs 2) "action")))
    (is (= "//:mini_java_teavm" (get (get (get evs 2) "action") "label")))))

(deftest parse-bep-skips-blank-and-comment
  (let [evs (d/parse-bep "\n# ignore\n{\"id\":{\"started\":{}}}\n\n")]
    (is (= 1 (count evs)))
    (is (map? (get (get evs 0) "id")))))

(deftest cache-miss-fixture-is-building
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "cache-miss.jsonl")))]
    (is (some (fn [k] (= k :building)) (kinds notes)))
    (is (not (some (fn [k] (= k :cached)) (kinds notes))))
    (is (not (some (fn [k] (= k :failed)) (kinds notes))))
    (let [b (first (filter (fn [n] (= :building (:kind n))) notes))]
      (is (= "//:mini_java_teavm" (:label b)))
      (is (= "TeavmCompile" (:mnemonic b)))
      (is (= "local" (:strategy b)))
      (is (true? (:success b))))))

(deftest cache-hit-fixture-is-cached
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "cache-hit.jsonl")))]
    (is (some (fn [k] (= k :cached)) (kinds notes)))
    (is (not (some (fn [k] (= k :failed)) (kinds notes))))
    (let [c (first (filter (fn [n] (= :cached (:kind n))) notes))]
      (is (= "//:mini_java_teavm" (:label c)))
      (is (= "TeavmCompile" (:mnemonic c)))
      (is (str/includes? (or (:strategy c) "") "cache hit"))
      (is (true? (:success c))))))

(deftest failure-fixture-is-failed-with-log
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "failure.jsonl")))]
    (is (some (fn [k] (= k :failed)) (kinds notes)))
    (is (not (some (fn [k] (= k :cached)) (kinds notes))))
    (let [f (first (filter (fn [n] (= :failed (:kind n))) notes))]
      (is (= "//:mini_java_teavm" (:label f)))
      (is (= "TeavmCompile" (:mnemonic f)))
      (is (false? (:success f)))
      (is (string? (:log f)))
      (is (pos? (count (:log f))))
      (is (or (str/includes? (:log f) "cannot find symbol")
              (str/includes? (:log f) "TeavmCompile")
              (str/includes? (:log f) "failed"))))))

(deftest bazel-command-is-pure-and-includes-bep-flag
  (let [cmd (d/bazel-command {:targets ["//:mini_java_teavm"]
                              :bep-file "/tmp/bep.json"
                              :output-base "/tmp/ob"
                              :extra-args ["--keep_going"]})]
    (is (= "bazel" (first cmd)))
    (is (some (fn [a] (= a "--output_base=/tmp/ob")) cmd))
    (is (some (fn [a] (= a "build")) cmd))
    (is (some (fn [a] (= a "--build_event_json_file=/tmp/bep.json")) cmd))
    (is (some (fn [a] (= a "--color=no")) cmd))
    (is (some (fn [a] (= a "--keep_going")) cmd))
    (is (= "//:mini_java_teavm" (last cmd))))
  (testing "startup args sit before the subcommand"
    (let [cmd (d/bazel-command {:startup-args ["--host_jvm_args=-Xmx1g"]
                                :targets ["//:x"]
                                :bep-file "bep.json"})]
      (is (= "bazel" (first cmd)))
      (is (= "--host_jvm_args=-Xmx1g" (second cmd)))
      (is (= "build" (nth cmd 2))))))

(deftest dispatch-plan-cache-miss-emits-and-installs
  (let [ch (d/atom-channel)
        inst (d/recording-installer)
        r (d/dispatch-plan {:targets ["//:mini_java_teavm"]
                            :bep-file "bep.json"
                            :bep-text (slurp-fixture "cache-miss.jsonl")
                            :session ch
                            :installer inst
                            :key "test-key"})]
    (is (true? (:ok r)))
    (is (some (fn [a] (str/starts-with? a "--build_event_json_file=")) (:command r)))
    (is (some (fn [n] (= :building (:kind n))) (:notifications r)))
    (is (= (d/channel-notes ch) (:notifications r)))
    (is (map? (:installed r)))
    (is (= "test-key" (:key (:installed r))))
    (is (pos? (count (:outputs (:installed r)))))
    (is (= 1 (count (d/installer-log inst))))))

(deftest dispatch-plan-cache-hit-does-not-fail
  (let [r (d/dispatch-plan {:targets ["//:mini_java_teavm"]
                            :bep-text (slurp-fixture "cache-hit.jsonl")})]
    (is (true? (:ok r)))
    (is (some (fn [n] (= :cached (:kind n))) (:notifications r)))
    (is (map? (:installed r)))))

(deftest dispatch-plan-failure-skips-install
  (let [inst (d/recording-installer)
        r (d/dispatch-plan {:targets ["//:mini_java_teavm"]
                            :bep-text (slurp-fixture "failure.jsonl")
                            :installer inst})]
    (is (false? (:ok r)))
    (is (some (fn [n] (= :failed (:kind n))) (:notifications r)))
    (is (nil? (:installed r)))
    (is (= 0 (count (d/installer-log inst))))
    (let [f (first (filter (fn [n] (= :failed (:kind n))) (:notifications r)))]
      (is (pos? (count (:log f)))))))

;; ── the in-guest route (folded from build_guest_test.vs with vs.build-guest; every assertion kept) ─────────────
(defn- thrown-data [f]
  (try (f) :no-throw (catch :default e (ex-data e))))

(defn- thrown-msg [f]
  (try (f) :no-throw (catch :default e (ex-message e))))

;; the session: a build session over the workspace — fs, clocks, stdio; no network
(def session-grant
  {:dirs {"/ws" {:guest "/ws" :perms :read-write}}
   :stdio :pipe
   :clock :system})

;; a compile action's grant: read inputs / write outputs only (§3.6)
(def compile-grant {:dirs {"/ws" {:guest "/ws" :perms :read-write}}})

(defn- stand-in-compile
  "a pure stand-in compile body: each source path → its output path and a compiled string"
  [r inputs]
  (into (sorted-map)
        (map (fn [e] [(str (key e) "c") (str "compiled:" (val e))]) inputs)))

(def compile-action
  {:label "//mini/py:leg" :key "k-compile"
   :tool {:id :basilisp-stand-in :world #{:fs}}
   :grant compile-grant
   :run stand-in-compile})

;; NEGATIVE FIXTURE: a fetch-shaped tool whose world asks for sockets the session never granted
(def sockets-action
  {:label "//mini/py:fetch" :key "k-fetch"
   :tool {:id :pip-fetch :world #{:fs "wasi:sockets/tcp"}}
   :grant compile-grant
   :run (fn [r inputs] (throw (ex-info "body must not run" {})))})

(def verbatim
  "this action can't run in-guest: its tool needs wasi:sockets, session grant has none — dispatching to host Bazel")

(deftest in-guest-compile-under-grant
  (let [res (d/run-action session-grant compile-action {"/ws/mini/leg.py" "x = 1"})]
    (is (= :guest (:route res)))
    (is (= {"/ws/mini/leg.pyc" "compiled:x = 1"} (:outputs res)))
    (is (contains? (:granted res) "wasi:filesystem/types"))
    (is (= ["fs"] (:host-ops res)))
    (is (= {:label "//mini/py:leg" :key "k-compile" :tier 1 :outcome :built :ms 0 :route :guest} (:log-row res)))))

(deftest in-guest-run-is-deterministic
  (let [in {"/ws/a.py" "a" "/ws/b.py" "b"}]
    (is (= (:outputs (d/run-action session-grant compile-action in))
           (:outputs (d/run-action session-grant compile-action in))))))

(deftest roots-restored-after-run
  (roots/bind-roots! nil)
  (d/run-action session-grant compile-action {"/ws/a.py" "a"})
  (is (nil? cap/*roots*))
  (try (d/run-action session-grant sockets-action {}) (catch :default e nil))
  (is (nil? cap/*roots*)))

(deftest tool-runs-under-its-instance-roots
  (let [seen (atom nil)
        act  (assoc compile-action :run (fn [r inputs] (reset! seen (roots/granted-caps cap/*roots*)) {}))]
    (d/run-action session-grant act {})
    (is (= #{"wasi:filesystem/types" "wasi:filesystem/preopens"} @seen))))

(deftest grant-refusal-fixture-fails-naming-the-capability
  (let [msg  (thrown-msg #(d/run-action session-grant sockets-action {}))
        data (thrown-data #(d/run-action session-grant sockets-action {}))]
    (is (= verbatim msg))
    (is (= "grant-refusal" (:code data)))
    (is (= "wasi:sockets/tcp" (:capability data)))
    (is (= :session (:stage data)))
    (is (= "//mini/py:fetch" (:label data)))))

(deftest grant-refusal-falls-back-to-host-dispatch
  (let [calls (atom [])
        host  (fn [action inputs refusal] (swap! calls conj [(:label action) (:capability refusal)]) :host-built)
        res   (d/run-action session-grant sockets-action {} {:host-dispatch host})]
    (is (= :host (:route res)))
    (is (= verbatim (:explanation res)))
    (is (= "wasi:sockets/tcp" (:capability res)))
    (is (= :host-built (:result res)))
    (is (= [["//mini/py:fetch" "wasi:sockets/tcp"]] @calls))))

(deftest refusal-names-the-capability-when-package-partly-granted
  (let [g   (assoc session-grant :random :system)
        act (assoc sockets-action :tool {:id :t :world #{"wasi:random/insecure-seed" "wasi:clocks/wall-clock"}})
        r   (d/check-action (d/session-roots (dissoc g :random)) act)]
    (is (= false (:ok r)))
    (is (= "wasi:random/insecure-seed" (:capability r)))
    (is (= "this action can't run in-guest: its tool needs wasi:random, session grant has none — dispatching to host Bazel"
           (:explanation r))))
  (let [r (d/check-action (d/session-roots session-grant)
                              (assoc sockets-action :tool {:id :t :world #{"wasi:cli/environment"}}))]
    (is (= "wasi:cli/environment" (:capability r)))
    (is (re-find #"its tool needs wasi:cli/environment, session grant has only wasi:cli/" (:explanation r)))))

(deftest action-grant-may-not-widen-the-session
  (let [act  (assoc compile-action :grant (assoc compile-grant :net {:tcp true}))
        data (thrown-data #(d/run-action session-grant act {}))]
    (is (= "grant-refusal" (:code data)))
    (is (= :grant (:stage data)))
    (is (= "wasi:sockets/instance-network" (:capability data)))
    (is (= "this action can't run in-guest: its action grant needs wasi:sockets, session grant has none — dispatching to host Bazel"
           (:explanation data)))))

(deftest world-mismatch-caught-at-instance-start
  (let [ran  (atom false)
        act  (assoc compile-action :grant {} :run (fn [r inputs] (reset! ran true) {}))
        data (thrown-data #(d/run-action session-grant act {}))]
    (is (= "world-mismatch" (:code data)))
    (is (= :instance (:stage data)))
    (is (= "wasi:filesystem/types" (:capability data)))
    (is (= false @ran))))

(deftest host-ops-are-grant-derived
  (is (= [] (d/host-ops (d/session-roots {}))))
  (is (= ["fs" "timer"] (d/host-ops (d/session-roots session-grant))))
  (is (= ["fetch" "fs" "net" "random" "timer"]
         (d/host-ops (d/session-roots (assoc session-grant :net {:tcp true} :http {:outgoing true} :random :system))))))

;; ── the dispatch: the in-guest route is a case of it ───────────────────────────────────────────────────────────
(deftest dispatch-routes-are-cases
  (is (= #{:guest :host} d/routes))
  (is (= :guest (d/route-of {:guest-actions {"//mini/py:leg" compile-action}} {:label "//mini/py:leg"})))
  (is (= :host (d/route-of {:guest-actions {"//mini/py:leg" compile-action}} {:label "//:mini_java_teavm"})))
  (is (= :host (d/route-of {} {:label "//mini/py:leg"})))
  (testing "the in-guest case answers in-guest; a refused one falls back to the host case with the §3.6 text"
    (let [ch (d/atom-channel)
          g (d/dispatch-action {:guest-actions {"//mini/py:leg" compile-action} :session-grant session-grant
                                :inputs (fn [e] {"a.py" "x"})} ch {:label "//mini/py:leg" :key "k1"})]
      (is (= {:outcome :built :tier 1 :route :guest} (select-keys g [:outcome :tier :route])))
      (is (= {"a.pyc" "compiled:x"} (:outputs g))))
    (let [ch (d/atom-channel)
          h (d/dispatch-action {:guest-actions {"//mini/py:fetch" sockets-action} :session-grant session-grant
                                :bep-text "" :bep-for (fn [e] (slurp-fixture "cache-miss.jsonl"))}
                               ch {:label "//mini/py:fetch" :key "k2"})]
      (is (= :host (:route h)))
      (is (= verbatim (:log (first (filter (fn [n] (= :refused (:kind n))) (d/channel-notes ch)))))))))

;; ── W6B-1 box rehearsal (ds-lanes; Coordinator 11:02 PM ET): BEP in Bazel 8's real JSON shape ───────────────────
;; Bazel writes --build_event_json_file with proto3 JsonFormat (build_event_stream.proto, release-8.4.0): default values are
;; OMITTED (a failed action has no "success" key; a failed target has no "success" key), ActionExecuted.label is
;; deprecated (the label lives in id.actionCompleted), primaryOutput / stderr are File messages ({name uri pathPrefix}),
;; there is no "strategy" field (strategyDetails is a list of Any/SpawnExec), successful actions are published only with
;; --build_event_publish_all_actions, and a build whose actions all hit the action cache executes NONE — the stream then
;; carries only targetCompleted + namedSetOfFiles. The fixtures under bep/bazel8/ are written to that schema.
(def ^:private teavm-bin "/va/ob1/execroot/_main/bazel-out/k8-fastbuild/bin/")
(def ^:private teavm-wasm (str teavm-bin "mini_java_teavm.teavm/classes.wasm"))
;; teavm_library's DefaultInfo: wasm, shim, caps (bazel/rules_vs/teavm/defs.bzl)
(def ^:private teavm-outs [teavm-wasm (str teavm-bin "mini_java_teavm.teavm.shim.edn") (str teavm-bin "mini_java_teavm.teavm.caps.edn")])

(deftest bazel8-command-publishes-all-actions
  (is (some (fn [a] (= a "--build_event_publish_all_actions"))
            (d/bazel-command {:targets ["//:mini_java_teavm"] :bep-file "bep.json"}))))

(deftest bazel8-miss-is-building-with-labels-and-paths
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "bazel8/miss.jsonl")))
        b (first (filter (fn [n] (= "TeavmCompile" (:mnemonic n))) notes))]
    (is (= [:building :building :building] (kinds notes)))
    (is (every? (fn [n] (= "//:mini_java_teavm" (:label n))) notes))
    (is (true? (:success b)))
    (is (= teavm-wasm (:output b)))))

(deftest bazel8-cached-build-executes-nothing-and-is-cached
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "bazel8/cached.jsonl")))]
    (is (= [:cached] (kinds notes)))
    (is (= "//:mini_java_teavm" (:label (first notes))))
    (is (true? (:success (first notes))))
    (is (= teavm-outs (:outputs (first notes))))))

(deftest bazel8-strategy-details-cache-hit-is-cached
  (let [ev {"id" {"actionCompleted" {"primaryOutput" "bazel-out/k8-fastbuild/bin/x.wasm" "label" "//:x"}}
            "action" {"success" true "type" "TeavmCompile"
                      "strategyDetails" [{"@type" "type.googleapis.com/tools.protos.SpawnExec"
                                          "runner" "disk cache hit" "cacheHit" true}]}}]
    (is (= [:cached] (kinds (d/notifications [ev]))))
    (is (= "disk cache hit" (:strategy (first (d/notifications [ev])))))))

(deftest bazel8-failure-omitted-success-is-failed
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "bazel8/failure.jsonl")))
        f (first notes)]
    (is (= [:failed :failed] (kinds notes)))
    (is (every? (fn [n] (= "//:mini_java_teavm" (:label n))) notes))
    (is (= "TeavmCompile" (:mnemonic f)))
    (is (false? (:success f)))
    (is (str/includes? (:log f) "(Exit 1): java failed"))
    (is (str/includes? (:log f) "/va/ob1/execroot/_main/bazel-out/_tmp/actions/stderr-4711"))))

(deftest bazel8-dispatch-plan-installs-target-outputs
  (testing "cache miss: installs the target's default outputs"
    (let [inst (d/recording-installer)
          r (d/dispatch-plan {:targets ["//:mini_java_teavm"] :bep-text (slurp-fixture "bazel8/miss.jsonl") :installer inst})]
      (is (true? (:ok r)))
      (is (= {:label "//:mini_java_teavm" :outputs teavm-outs :key nil} (:installed r)))))
  (testing "second build, nothing executed: :cached, still installs"
    (let [r (d/dispatch-plan {:targets ["//:mini_java_teavm"] :bep-text (slurp-fixture "bazel8/cached.jsonl")})]
      (is (true? (:ok r)))
      (is (= teavm-outs (:outputs (:installed r))))))
  (testing "failure: not ok, nothing installed"
    (let [inst (d/recording-installer)
          r (d/dispatch-plan {:targets ["//:mini_java_teavm"] :bep-text (slurp-fixture "bazel8/failure.jsonl") :installer inst})]
      (is (false? (:ok r)))
      (is (nil? (:installed r)))
      (is (= 0 (count (d/installer-log inst)))))))
