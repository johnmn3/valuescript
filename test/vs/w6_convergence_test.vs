;; vs-test-timeout: 300
(ns w6-convergence-test
  "Wave 6 PREP convergence (claude/bazel-w6-prep): the three prep lanes behind engine B.
   - vs.host convergence (Bazel IMPL-PLAN §2.3, capability plan §8.2): VS_HOST_OPS grant-derived at launch, the
     startup check-world! of a required-families manifest (with Roots and without), the dispatch's host-ops converged.
   - §3.4 step 4: vs.build-engine/run-plan (lookup → hit: install → miss: route → put + install, action log) over
     vs.build-dispatch/engine-routes: an in-guest action (W6-C), a refused one falling back to host Bazel with the
     §3.6 explanation on the session channel, a host-Bazel action from its BEP stream (W6-B), a host failure in the
     §3.4 failure shape, and W6-A's reload installer behind W6-B's Installer hand-off."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cap :as cap]
            [vs.host :as host]
            [vs.host.roots :as roots]
            [vs.build-engine :as eng]
            [vs.build-install :as bi]
            [vs.build-dispatch :as d]
            [vs.toolchain.build-cas :as cas]))

(defn- thrown [f] (try (f) :no-throw (catch :default e {:msg (ex-message e) :data (ex-data e)})))

(def session-grant {:dirs {"/ws" {:guest "/ws" :perms :read-write}} :stdio :pipe :clock :system})
(def compile-grant {:dirs {"/ws" {:guest "/ws" :perms :read-write}}})

;; ── vs.host convergence ──────────────────────────────────────────────────────────────────────────────────────────
(deftest grant-derived-announcement
  (let [r (roots/roots-from-grant session-grant :wasi)]
    (testing "the families a grant serves, sorted; the wire format unchanged. `fs` is never announced (H5): a grant's
              :dirs are WASI preopens, and no host serves file ops as frames"
      (is (= ["timer"] (host/grant-ops r)))
      (is (= "timer" (host/announce r)))
      (is (= {"VS_HOST_OPS" "timer"} (host/launch-env session-grant)))
      (is (= {"VS_HOST_OPS" "timer" "VS_HOST" "wasmtime"} (host/launch-env session-grant :wasi "wasmtime"))))
    (testing "an empty grant announces nothing"
      (is (= "" (host/announce (roots/roots-from-grant {} :wasi)))))
    (testing "the in-guest route's host-ops (vs.build-dispatch) IS vs.host/grant-ops (one derivation)"
      (is (= (host/grant-ops r) (d/host-ops r))))))

(deftest startup-check-world
  (testing "no Roots bound: the manifest against the announcement (check-announced!, no grant)"
    (let [prev cap/*roots*]
      (roots/bind-roots! nil)
      (try
        (is (= #{:timer :random} (host/check-announced! #{:timer} #{:timer :random})))
        (let [t (thrown (fn [] (host/check-announced! #{:fetch :timer} #{:timer :random})))]
          (is (= "missing-family" (:code (:data t))))
          (is (= :fetch (:family (:data t))))
          (is (str/starts-with? (:msg t) "program requires :fetch (wasi:http/types) — host serves")))
        (finally (roots/bind-roots! prev)))))
  (testing "Roots: check-world! (required grant served-ops), the one API — the capability check, one precise error at startup"
    (let [prev cap/*roots*]
      (roots/bind-roots! (roots/roots-from-grant session-grant :wasi))
      (try
        (is (contains? (host/check-world! #{:fs} cap/*roots* #{:opfs :timer :random}) "wasi:filesystem/types"))
        (let [t (thrown (fn [] (host/check-world! #{:net} cap/*roots* #{:opfs :timer :random})))]
          (is (= "missing-grant" (:code (:data t))))
          (is (str/starts-with? (:msg t) "program requires :net (wasi:sockets/network) — host serves")))
        (finally (roots/bind-roots! prev))))))


(deftest startup-one-check-world-api
  (testing "startup! with a grant goes through check-world! (required grant served-ops); without, check-announced!"
    (let [prev cap/*roots*]
      (try
        (let [s (host/startup! #{:fs} session-grant :wasi)]
          (is (some? (:roots s)))
          (is (contains? (:granted s) "wasi:filesystem/types")))
        (is (= "missing-grant" (:code (:data (thrown (fn [] (host/startup! #{:net} session-grant :wasi)))))))
        (roots/bind-roots! nil)
        (is (= #{} (host/served)) "under vs test the announcement is empty")
        (is (= #{} (:granted (host/startup! #{}))))
        (let [t (thrown (fn [] (host/startup! #{:timer})))]
          (is (= "missing-family" (:code (:data t))))
          (is (str/starts-with? (:msg t) "program requires :timer (wasi:clocks/wall-clock) — host serves")))
        (finally (roots/bind-roots! prev))))))

;; ── §3.4 step 4: engine B dispatch over the Wave 6 routes ─────────────────────────────────────────────────────────
(def rule :vs.build/w6-conv-1)
(defn- act [label] {:rule rule :tool {:id label :digest "w6-conv-1"} :cmd [label] :env {} :grant nil})

(defn- g0 []
  (-> (eng/empty-graph)
      (eng/add-unit :py :ns) (eng/add-unit :fetch :ns) (eng/add-unit :teavm :ns) (eng/add-unit :app :ns)
      (assoc-in [:units :py :label] "//mini/py:leg")
      (assoc-in [:units :fetch :label] "//mini/py:fetch")
      (assoc-in [:units :teavm :label] "//:mini_java_teavm")
      (assoc-in [:units :app :label] "//mini:app")
      (eng/set-action :py (act "py")) (eng/set-action :fetch (act "fetch"))
      (eng/set-action :teavm (act "teavm")) (eng/set-action :app (act "app"))
      (eng/add-dep :app :py) (eng/add-dep :app :teavm)
      (eng/set-digest :py "p0") (eng/set-digest :fetch "f0") (eng/set-digest :teavm "t0") (eng/set-digest :app "a0")))

(def bep-miss
  (str "{\"id\":{\"started\":{}},\"started\":{\"uuid\":\"w6\",\"command\":\"build\"}}\n"
       "{\"id\":{\"actionCompleted\":{\"primaryOutput\":\"bazel-out/bin/mini_java_teavm.wasm\",\"label\":\"//:mini_java_teavm\"}},"
       "\"action\":{\"label\":\"//:mini_java_teavm\",\"type\":\"TeavmCompile\",\"success\":true,\"exitCode\":0,\"strategy\":\"local\"}}\n"
       "{\"id\":{\"targetCompleted\":{\"label\":\"//:mini_java_teavm\"}},\"completed\":{\"success\":true}}\n"
       "{\"id\":{\"buildFinished\":{}},\"finished\":{\"overallSuccess\":true,\"exitCode\":{\"code\":0,\"name\":\"SUCCESS\"}}}\n"))

(def bep-fail
  (str "{\"id\":{\"actionCompleted\":{\"primaryOutput\":\"bazel-out/bin/mini_java_teavm.wasm\",\"label\":\"//:mini_java_teavm\"}},"
       "\"action\":{\"label\":\"//:mini_java_teavm\",\"type\":\"TeavmCompile\",\"success\":false,\"exitCode\":1,\"strategy\":\"local\"}}\n"
       "{\"id\":{\"buildFinished\":{}},\"finished\":{\"overallSuccess\":false,\"exitCode\":{\"code\":1,\"name\":\"BUILD_FAILURE\"}}}\n"))

(def guest-actions
  {"//mini/py:leg" {:label "//mini/py:leg" :tool {:id :basilisp-stand-in :world #{:fs}} :grant compile-grant
                    :run (fn [r inputs] {"leg.pyc" (str "compiled:" inputs)})}
   "//mini/py:fetch" {:label "//mini/py:fetch" :tool {:id :fetcher :world #{"wasi:sockets/tcp"}} :grant compile-grant
                      :run (fn [r inputs] (throw (ex-info "the body never runs" {})))}})

(deftest dispatch-wiring
  (let [g (g0)
        {g1 :graph pl :plan} (eng/edit g #{:py :teavm :fetch} {} {:py "p1" :teavm "t1" :fetch "f1"})
        ch (d/atom-channel)
        inst (d/reload-installer g1)
        routes (d/engine-routes {:guest-actions guest-actions :session-grant session-grant :inputs (fn [e] "src")
                                 :bep-for (fn [e] bep-miss) :session ch :installer inst})
        g2 (eng/run-plan g1 pl routes 0)
        by (into {} (map (fn [row] [(:label row) row]) (:log g2)))]
    (testing "every dirty unit ran, dependency-first, each by its route"
      (is (= #{"//mini/py:fetch" "//mini/py:leg" "//:mini_java_teavm" "//mini:app"} (set (map :label (:log g2)))))
      (is (= "//mini:app" (:label (last (:log g2)))) "the dependent runs after what it depends on")
      (is (= 4 (count (:log g2))))
      (is (= {:tier 1 :outcome :built} (select-keys (get by "//mini/py:leg") [:tier :outcome])) "in-guest")
      (is (= {:tier 3 :outcome :built} (select-keys (get by "//:mini_java_teavm") [:tier :outcome])) "host Bazel")
      (is (= {:tier 3 :outcome :built} (select-keys (get by "//mini/py:fetch") [:tier :outcome])) "refused → host"))
    (testing "the refusal's §3.6 explanation is on the session channel, verbatim"
      (is (some (fn [n] (and (= :refused (:kind n))
                             (= "this action can't run in-guest: its tool needs wasi:sockets, session grant has none — dispatching to host Bazel"
                                (:log n))))
                (d/channel-notes ch))))
    (testing "the in-guest outputs and the host outputs are installed through W6-A's installer"
      (let [ins (d/reload-installed inst)]
        (is (= 4 (count ins)))
        (is (= {"leg.pyc" "compiled:src"} (:outputs (first (filter (fn [s] (= (:unit s) :py)) ins)))))
        (is (= ["bazel-out/bin/mini_java_teavm.wasm"] (:outputs (first (filter (fn [s] (= (:unit s) :teavm)) ins)))))
        (testing "installing :py leaves :app reload-pending (W6-A behind W6-B's hand-off)"
          (is (= [:app] (:reload (first (filter (fn [s] (= (:unit s) :py)) ins))))))))
    (testing "a second run of the same plan: every action a tier-1 hit, installed again, nothing re-executed"
      (let [g3 (eng/run-plan g2 pl {:execute (fn [_] (throw (ex-info "must not execute" {}))) :install! (fn [_ _ _] nil)} 0)]
        (is (= [1 1 1 1] (mapv :tier (drop 4 (:log g3)))))
        (is (every? (fn [r] (= :hit (:outcome r))) (drop 4 (:log g3))))))))

(deftest dispatch-cas-and-failure
  (testing "a miss puts its manifest to the CAS; a fresh graph over the same CAS hits tier 2"
    (let [t (cas/mem-tier)
          {g1 :graph pl :plan} (eng/edit (assoc (g0) :cas t) #{:teavm} {} {:teavm "t9"})
          routes (d/engine-routes {:bep-for (fn [e] bep-miss)})
          g2 (eng/run-plan g1 pl routes 0)
          k (:key (first (filter (fn [e] (= :teavm (:unit e))) (:actions pl))))]
      (is (some? (cas/get-manifest t k)))
      (let [{g4 :graph pl4 :plan} (eng/edit (assoc (g0) :cas t) #{:teavm} {} {:teavm "t9"})
            g5 (eng/run-plan g4 pl4 {:execute (fn [_] (throw (ex-info "must not execute" {})))} 0)]
        (is (= {:tier 2 :outcome :hit} (select-keys (first (filter (fn [r] (= "//:mini_java_teavm" (:label r))) (:log g5))) [:tier :outcome]))))))
  (testing "a failed host build throws the §3.4 failure shape"
    (let [{g1 :graph pl :plan} (eng/edit (g0) #{:teavm} {} {:teavm "t2"})
          t (thrown (fn [] (eng/run-plan g1 pl (d/engine-routes {:bep-for (fn [e] bep-fail)}) 0)))]
      (is (= "//:mini_java_teavm" (:label (:data t))))
      (is (= 3 (:tier (:data t))))
      (is (some? (:key (:data t))))
      (is (contains? (:data t) :log-tail)))))
