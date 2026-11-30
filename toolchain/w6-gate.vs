(ns vs.tool.w6-gate
  "w6-gate — the box-and-venue checks of the WAVE 6 GATE filing (lanes/w6-gate/job-requests/W6-GATE.md), over the
   converged dispatch (vs.build-dispatch), engine B (vs.build-engine) and install/reload (vs.build-install):
     bin/vs run toolchain/w6-gate.vs w6c            W6-C: in-guest route under grant; the grant-refusal fixture's §3.6
                                                    explanation VERBATIM with the host fallback; the instance-start world
                                                    check; the startup check (check-announced!, no grant) catching a host/program mismatch
     bin/vs run toolchain/w6-gate.vs w6a <bep.json> [bazel-exit]  W6-A live: a host-Bazel BEP stream of the :lpy leg
                                                    (basilisp_library //:mini_paths, examples/lpy-mini) through engine B's
                                                    dispatch: notifications, install of the .lpy.leg, dependent reload-pending
     bin/vs run toolchain/w6-gate.vs w6b <bep.json> [bazel-exit]  W6-B: a host-Bazel BEP stream (--build_event_json_file of a
                                                    TeaVM build of //:mini_java_teavm) through engine B's dispatch: the
                                                    session notifications, the install through W6-A's reload installer,
                                                    the dependent left reload-pending (:wait-crossing)
   <bep.json> is relative to the cwd (the guest root); [bazel-exit] is the recorded exit of the Bazel command (optional).
   BUILD VERDICT FIRST (vs.build-dispatch/bep-verdict): a nonzero recorded exit, a missing buildFinished, a
   buildFinished other than SUCCESS, or any failed action/target makes `W6-x build-succeeded FAIL · <reason>` and
   every other row of that leg FAIL with the same reason — a failed build is never certified as built.
   One `W6-x <check> PASS|FAIL …` line per check, then
   `W6-x GATE PASS|FAIL`. Exit 0 PASS · 1 FAIL · 2 usage." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.host :as host]
            [vs.host.roots :as roots]
            [vs.build-engine :as eng]
            [vs.build-install :as bi]
            [vs.build-dispatch :as d]))

(def verbatim
  "this action can't run in-guest: its tool needs wasi:sockets, session grant has none — dispatching to host Bazel")

(def session-grant {:dirs {"/ws" {:guest "/ws" :perms :read-write}} :stdio :pipe :clock :system})
(def compile-grant {:dirs {"/ws" {:guest "/ws" :perms :read-write}}})

(defn- stand-in [r inputs] (into (sorted-map) (map (fn [e] [(str (key e) "c") (str "compiled:" (val e))]) inputs)))

(def compile-action {:label "//mini/py:leg" :key "k-compile" :tool {:id :basilisp-stand-in :world #{:fs}}
                     :grant compile-grant :run stand-in})
(def sockets-action {:label "//mini/py:fetch" :key "k-fetch" :tool {:id :fetcher :world #{"wasi:sockets/tcp"}}
                     :grant compile-grant :run (fn [r i] (throw (ex-info "the body never runs" {})))})
(def mismatch-action {:label "//mini/py:fs-tool" :key "k-mm" :tool {:id :fs-tool :world #{:fs}}
                      :grant {:stdio :pipe} :run (fn [r i] (throw (ex-info "the body never runs" {})))})

(defn- line [gate check ok detail]
  (println (str gate " " check " " (if ok "PASS" "FAIL") (if (str/blank? detail) "" (str " · " detail))))
  ok)

(defn- thrown [f] (try (f) nil (catch :default e {:msg (ex-message e) :data (ex-data e)})))

(defn w6c []
  (let [ch (d/atom-channel)
        g (d/dispatch-action {:guest-actions {"//mini/py:leg" compile-action} :session-grant session-grant
                              :inputs (fn [e] {"mini_paths.py" "src"})} ch {:label "//mini/py:leg" :key "k1"})
        a (line "W6-C" "in-guest-under-grant" (and (= :guest (:route g)) (= {"mini_paths.pyc" "compiled:src"} (:outputs g)))
                (str "route " (:route g) " outputs " (pr-str (:outputs g))))
        ch2 (d/atom-channel)
        fell (atom nil)
        h (d/run-action session-grant sockets-action {} {:host-dispatch (fn [act i refusal] (reset! fell refusal) :host-ran)})
        b (line "W6-C" "grant-refusal-verbatim" (= verbatim (:explanation h)) (str "\"" (:explanation h) "\""))
        c (line "W6-C" "host-fallback" (and (= :host (:route h)) (= :host-ran (:result h)) (= "wasi:sockets/tcp" (:capability h)))
                (str "route " (:route h) " capability " (:capability h)))
        mm (thrown (fn [] (d/run-action session-grant mismatch-action {})))
        e (line "W6-C" "instance-start-world-check" (= "world-mismatch" (:code (:data mm))) (or (:msg mm) "no throw"))
        prev cap/*roots*
        sw (do (roots/bind-roots! nil)
               (try (thrown (fn [] (host/check-announced! #{:fs :fetch} #{:fs :timer})))
                    (finally (roots/bind-roots! prev))))
        f (line "W6-C" "startup-check-world" (and (= "missing-family" (:code (:data sw)))
                                                  (str/starts-with? (or (:msg sw) "") "program requires :fetch"))
                (or (:msg sw) "no throw"))
        ok (and a b c e f)]
    (println (str "W6-C GATE " (if ok "PASS" "FAIL")))
    ok))

(defn- host-leg
  "one unit built by host Bazel (BEP text), dispatched through engine B into W6-A's reload installer; its dependent
   :app left reload-pending under the default policy (:wait-crossing, DP-3)"
  [gate bep-path exit unit label rule suffix]
  (let [text (slurp bep-path)
        v (d/bep-verdict (d/parse-bep text) exit)
        built (:ok v)
        why (fn [detail] (if built detail (str "build failed: " (:reason v) " · " detail)))
        v0 (line gate "build-succeeded" built (:reason v))
        g (-> (eng/empty-graph) (eng/add-unit unit :ns) (eng/add-unit :app :ns) (eng/add-dep :app unit)
              (assoc-in [:units unit :label] label) (assoc-in [:units :app :label] "//mini:app")
              (eng/set-action unit {:rule rule :tool {:id (name unit) :digest "w6-gate"} :cmd ["bazel"] :env {} :grant nil})
              (eng/set-action :app {:rule :vs.build/vs-leg :tool {:id "vs" :digest "w6-gate"} :cmd ["vs"] :env {} :grant nil})
              (eng/set-digest unit "u0") (eng/set-digest :app "a0"))
        {g1 :graph pl :plan} (eng/edit g #{unit} {} {unit "u1"})
        ch (d/atom-channel)
        inst (d/reload-installer g1)
        pl1 {:units [unit] :actions (filterv (fn [e] (= unit (:unit e))) (:actions pl))}
        r (try {:g (eng/run-plan g1 pl1 (d/engine-routes {:bep-for (fn [e] text) :session ch :installer inst}) 0)}
               (catch :default e {:err (ex-message e) :data (ex-data e)}))
        kinds (mapv :kind (d/channel-notes ch))
        ins (first (d/reload-installed inst))
        row (last (:log (:g r)))
        a (line gate "dispatched-via-host" (and built (nil? (:err r)) (= 3 (:tier row)) (= :built (:outcome row)) (= label (:label row)))
                (why (if (:err r) (str "error " (:err r)) (str "log " (pr-str (select-keys row [:label :tier :outcome]))))))
        b (line gate "bep-notifications" (and built (some (fn [k] (or (= k :building) (= k :cached))) kinds)) (why (pr-str kinds)))
        c (line gate "installed" (and built (some (fn [p] (str/ends-with? (str p) suffix)) (:outputs ins))) (why (pr-str (:outputs ins))))
        e (line gate "dependent-reload-pending" (and built (= [:app] (:reload ins))) (why (str "reload " (pr-str (:reload ins)) " policy " bi/default-policy)))
        ok (and v0 a b c e)]
    (println (str gate " GATE " (if ok "PASS" "FAIL")))
    ok))

(defn w6b [bep-path exit] (host-leg "W6-B" bep-path exit :teavm "//:mini_java_teavm" :vs.build/teavm "classes.wasm"))
(defn w6a [bep-path exit] (host-leg "W6-A" bep-path exit :lpy "//:mini_paths" :vs.build/lpy ".lpy.leg"))

(let [[mode p x] (vec *command-line-args*)
      exit (when x (if (re-matches #"-?[0-9]+" x) (parse-long x) (do (println (str "usage: bazel-exit must be an integer, got " x)) (System/exit 2))))
      ok (cond (= mode "w6c") (w6c)
               (and (= mode "w6a") p) (w6a p exit)
               (and (= mode "w6b") p) (w6b p exit)
               :else (do (println "usage: w6-gate.vs w6c | w6a <bep.json> [bazel-exit] | w6b <bep.json> [bazel-exit]") (System/exit 2)))]
  (when-not ok (System/exit 1)))
