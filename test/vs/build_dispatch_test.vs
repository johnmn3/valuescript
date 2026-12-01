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

(deftest dispatch-plan-bazel8-bep-shape
  ;; the stream Bazel 8 writes with --build_event_publish_all_actions: the id's actionCompleted carries the
  ;; primaryOutput STRING and the label; the payload's primaryOutput is a File {"uri"} and the payload carries the label
  ;; too, as the real 8.9.0 captures (real-*.jsonl) do. The label-from-id fallback has its own test below.
  (let [r (d/dispatch-plan {:targets ["//:mini_java_teavm"] :bep-text (slurp-fixture "bazel8-teavm-miss.jsonl")})
        outs (:outputs (:installed r))]
    (is (true? (:ok r)))
    (is (= [:building :building :building] (kinds (:notifications r))))
    (is (= ["//java:mini_time" "//:mini_java_teavm" "//:mini_java_teavm"] (mapv :label (:notifications r))))
    (is (= ["Javac" "TeavmCompile" "TeavmShimIndex"] (mapv :mnemonic (:notifications r))))
    (is (every? string? outs))
    (is (some (fn [o] (= o "/ob/execroot/_main/bazel-out/k8-fastbuild/bin/mini_java_teavm.teavm/classes.wasm")) outs) "the File's uri, normalized to its path")))

(deftest dispatch-plan-bazel8-bep-lpy
  (let [r (d/dispatch-plan {:targets ["//:mini_paths"] :bep-text (slurp-fixture "bazel8-lpy-miss.jsonl")})]
    (is (true? (:ok r)))
    (is (= [:building] (kinds (:notifications r))))
    (is (= "//:mini_paths" (:label (:installed r))))
    (is (= ["/ob/execroot/_main/bazel-out/k8-fastbuild/bin/mini_paths.lpyjar/lpy/mini_paths.lpy.leg"] (:outputs (:installed r))))))
;; ── the real Bazel BEP shape (Toby's 1:24 AM ET venue run: two defects; these keep the fixture tests above) ──────────
(def real-root "/home/john/.cache/bazel/_bazel_john/3f1c/execroot/_main")

(deftest bazel-command-publishes-all-actions
  (testing "without --build_event_publish_all_actions Bazel's BEP has no event for a successful action"
    (let [cmd (d/bazel-command {:targets ["//:mini_java_teavm"] :bep-file "bep.json"})]
      (is (some (fn [a] (= a "--build_event_publish_all_actions=true")) cmd))
      (let [at (fn [x] (first (keep-indexed (fn [i a] (when (= a x) i)) cmd)))]
        (is (< (at "build") (at "--build_event_publish_all_actions=true")) "a build option, after the subcommand"))
      (is (= "//:mini_java_teavm" (last cmd))))))

(deftest output-path-normalizes-file-uris
  (is (= "/x/bazel-out/k8-fastbuild/bin/a.wasm" (d/output-path {"uri" "file:///x/bazel-out/k8-fastbuild/bin/a.wasm"})))
  (is (= "/x/a.wasm" (d/output-path {:uri "file:///x/a.wasm"})))
  (is (= "/x/a.wasm" (d/output-path "file:///x/a.wasm")))
  (is (= "bazel-out/k8-fastbuild/bin/a.wasm" (d/output-path "bazel-out/k8-fastbuild/bin/a.wasm")))
  (is (= "a.wasm" (d/output-path {"name" "a.wasm"})))
  (is (nil? (d/output-path nil))))

(deftest dispatch-plan-real-bep-teavm
  (let [inst (d/recording-installer)
        r (d/dispatch-plan {:targets ["//:mini_java_teavm"] :bep-text (slurp-fixture "real-teavm-miss.jsonl")
                            :installer inst :key "k-real"})
        outs (:outputs (:installed r))]
    (is (true? (:ok r)))
    (is (= [:building :building :building] (kinds (:notifications r))))
    (is (= ["Javac" "TeavmCompile" "TeavmShimIndex"] (mapv :mnemonic (:notifications r))))
    (is (= 3 (count outs)))
    (is (every? string? outs) "no {:uri …} map reaches the installer")
    (is (not-any? (fn [o] (str/starts-with? o "file://")) outs))
    (is (some (fn [o] (= o (str real-root "/bazel-out/k8-fastbuild/bin/mini_java_teavm.teavm/classes.wasm"))) outs))
    (is (= 1 (count (d/installer-log inst))))))

(deftest dispatch-plan-real-bep-lpy
  (let [r (d/dispatch-plan {:targets ["//:mini_paths"] :bep-text (slurp-fixture "real-lpy-miss.jsonl")})]
    (is (true? (:ok r)))
    (is (= [:building] (kinds (:notifications r))))
    (is (= "//:mini_paths" (:label (:installed r))))
    (is (= [(str real-root "/bazel-out/k8-fastbuild/bin/mini_paths.lpyjar/lpy/mini_paths.lpy.leg")] (:outputs (:installed r))))))

;; ── #7 PORT (Coordinator 3:11 PM ET): the Bazel 8 parts of claude/bazel-w6b-bep-rehearsal (36fa7643b5) on integration's
;; install set (the actions' primaryOutputs). File messages for stderr, the failureDetail message, strategyDetails cache
;; hits, the label in id.actionCompleted, no "success" key on a failure. Fixtures are the real J captures, or derived from
;; one line for line (bazel8-lpy-disk-cache-hit.jsonl: real-lpy-miss.jsonl plus a SpawnExec strategyDetails entry). ─────
(def real-leg (str real-root "/bazel-out/k8-fastbuild/bin/mini_paths.lpyjar/lpy/mini_paths.lpy.leg"))

(deftest real-bep-failure-log-names-the-stderr-file-and-the-failure
  (let [r (d/dispatch-plan {:targets ["//:mini_paths"] :bep-text (slurp-fixture "real-lpy-build-failure.jsonl")})
        fs (filter (fn [n] (= :failed (:kind n))) (:notifications r))
        a (first (filter (fn [n] (= "BasilispLibrary" (:mnemonic n))) fs))]
    (is (false? (:ok r)))
    (is (nil? (:installed r)))
    (is (= "//:mini_paths" (:label a)))
    (is (false? (:success a)) "proto3 JSON omits success=false: no key is a failure")
    (testing "stderr is a File message {name uri}: the log names its path"
      (is (str/includes? (:log a) (str real-root "/bazel-out/_tmp/actions/stderr-41"))))
    (testing "the action's failureDetail message reaches its log"
      (is (str/includes? (:log a) "lpy_action.sh failed: error executing BasilispLibrary command")))
    (testing "the target's failureDetail message reaches the target's :failed note"
      (is (some (fn [n] (and (nil? (:mnemonic n)) (= "//:mini_paths" (:label n))
                             (str/includes? (or (:log n) "") "BasilispLibrary //:mini_paths failed: (Exit 1)")))
                fs)))))

(deftest bazel8-strategy-details-cache-hit-is-cached-and-installs-its-primary-output
  (let [inst (d/recording-installer)
        r (d/dispatch-plan {:targets ["//:mini_paths"] :bep-text (slurp-fixture "bazel8-lpy-disk-cache-hit.jsonl")
                            :installer inst :key "k-hit"})
        c (first (:notifications r))]
    (is (true? (:ok r)))
    (is (= [:cached] (kinds (:notifications r))) "Bazel 8 has no strategy field: strategyDetails[].runner / cacheHit")
    (is (= "disk cache hit" (:strategy c)))
    (is (= [real-leg] (:outputs (:installed r))) "a cached action's primaryOutput is in the install set")
    (is (= 1 (count (d/installer-log inst))))))

(deftest bazel8-cache-hit-flag-alone-is-cached
  (let [evs [{"id" {"actionCompleted" {"label" "//:a" "primaryOutput" "bazel-out/k8-fastbuild/bin/a.leg"}}
              "action" {"success" true "type" "X" "strategyDetails" [{"cacheHit" true}]}}]
        n (first (d/notifications evs))]
    (is (= :cached (:kind n)))
    (is (= "//:a" (:label n)) "the label from id.actionCompleted when the payload has none")
    (is (= "" (:strategy n)))))

(deftest bazel8-runner-without-cache-hit-is-building
  (let [evs [{"id" {"actionCompleted" {"label" "//:a"}}
              "action" {"success" true "type" "X" "strategyDetails" [{"runner" "linux-sandbox"}]}}]
        n (first (d/notifications evs))]
    (is (= :building (:kind n)))
    (is (= "linux-sandbox" (:strategy n)))))

(deftest bazel8-no-action-build-is-ok-and-installs-nothing
  ;; integration's install set is the actions' primaryOutputs (the 3:11 PM ET ruling keeps it): a build whose actions
  ;; all hit the local action cache publishes no action event, so it is ok and hands nothing to the installer
  (let [text (str/join "\n" (remove (fn [l] (str/includes? l "\"action\":")) (str/split (slurp-fixture "real-lpy-miss.jsonl") #"\n")))
        r (d/dispatch-plan {:targets ["//:mini_paths"] :bep-text text})]
    (is (true? (:ok r)))
    (is (= [] (:notifications r)))
    (is (nil? (:installed r)))))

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

;; ── build failure can never pass (Toby/landing lane 2026-11-30 4:15 AM ET: J's W6-A (2) BEP said BUILD_FAILURE and the
;;    gate tool printed :built + installed). Real Bazel 8 BEP JSON omits proto3 defaults: a failed action has no
;;    "success" key, a failed target's "completed" has none, and buildFinished has no overallSuccess. ───────────────────
(deftest build-finished-reads-real-streams
  (is (= {:success false :exit-name "BUILD_FAILURE" :exit-code 1}
         (d/build-finished (d/parse-bep (slurp-fixture "real-lpy-build-failure.jsonl")))))
  (is (= {:success false :exit-name "BUILD_FAILURE" :exit-code 1}
         (d/build-finished (d/parse-bep (slurp-fixture "real-lpy-finished-failure.jsonl")))))
  (is (= {:success true :exit-name "SUCCESS" :exit-code 0}
         (d/build-finished (d/parse-bep (slurp-fixture "real-lpy-miss.jsonl")))))
  (is (nil? (d/build-finished (d/parse-bep "")))))

(deftest real-failed-action-without-success-key-is-failed
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "real-lpy-build-failure.jsonl")))]
    (is (= [:failed :failed] (kinds notes)) "the action (no success key) and the target (no success key)")
    (is (every? (fn [n] (= "//:mini_paths" (:label n))) notes))
    (is (some (fn [n] (str/includes? (or (:log n) "") "wasm trap")) notes) "the trap in the stderr progress reaches a failed note")))

(deftest dispatch-plan-real-build-failure-installs-nothing
  (let [inst (d/recording-installer)
        r (d/dispatch-plan {:targets ["//:mini_paths"] :installer inst
                            :bep-text (slurp-fixture "real-lpy-build-failure.jsonl")})]
    (is (false? (:ok r)))
    (is (nil? (:installed r)))
    (is (= [] (vec (d/installer-log inst))))
    (is (= "BUILD_FAILURE" (:exit-name (:build-finished r))))))

(deftest dispatch-plan-finished-failure-alone-fails
  (testing "buildFinished BUILD_FAILURE fails the dispatch even when every action event says success"
    (let [inst (d/recording-installer)
          r (d/dispatch-plan {:targets ["//:mini_paths"] :installer inst
                              :bep-text (slurp-fixture "real-lpy-finished-failure.jsonl")})]
      (is (false? (:ok r)))
      (is (nil? (:installed r)))
      (is (= [] (vec (d/installer-log inst))))
      (is (= [:building :failed] (kinds (:notifications r))))
      (is (= "buildFinished BUILD_FAILURE (exit code 1)" (:log (last (:notifications r))))))))

(deftest host-route-throws-on-build-failure
  (doseq [f ["real-lpy-build-failure.jsonl" "real-lpy-finished-failure.jsonl"]]
    (let [routes (d/engine-routes {:bep-for (fn [e] (slurp-fixture f)) :session (d/atom-channel)
                                   :installer (d/recording-installer)})
          m (thrown-msg (fn [] ((:execute routes) {:label "//:mini_paths" :key "k"})))
          data (thrown-data (fn [] ((:execute routes) {:label "//:mini_paths" :key "k"})))]
      (is (= "host Bazel dispatch failed: //:mini_paths" m) f)
      (is (= 3 (:tier data)) f))))

(deftest bep-verdict-never-passes-a-failed-build
  (let [ok (d/parse-bep (slurp-fixture "real-lpy-miss.jsonl"))
        fail (d/parse-bep (slurp-fixture "real-lpy-build-failure.jsonl"))
        fin (d/parse-bep (slurp-fixture "real-lpy-finished-failure.jsonl"))
        legacy (d/parse-bep (slurp-fixture "failure.jsonl"))
        truncated (vec (butlast ok))]
    (is (= {:ok true :reason "buildFinished SUCCESS"} (d/bep-verdict ok nil)))
    (is (= {:ok true :reason "buildFinished SUCCESS, recorded exit 0"} (d/bep-verdict ok 0)))
    (testing "exit 1 recorded: FAIL even over a successful stream"
      (is (= {:ok false :reason "recorded Bazel exit 1 (must be 0)"} (d/bep-verdict ok 1))))
    (is (= {:ok false :reason "buildFinished BUILD_FAILURE (exit code 1)"} (d/bep-verdict fail nil)))
    (is (= {:ok false :reason "recorded Bazel exit 1 (must be 0)"} (d/bep-verdict fail 1)))
    (is (= {:ok false :reason "buildFinished BUILD_FAILURE (exit code 1)"} (d/bep-verdict fin nil)))
    (is (= {:ok false :reason "buildFinished BUILD_FAILURE (exit code 1)"} (d/bep-verdict legacy nil)))
    (is (= {:ok false :reason "BEP stream has no buildFinished event"} (d/bep-verdict truncated nil)))))
