;; vs-test-timeout: 300
(ns build-guest-test
  "Wave 6 PREP (W6-C): in-guest actions with the tool-world check against the session grant
   (IMPL-PLAN §3.6, §5 Wave 6; capability plan §6.3 / §8.2). Positive route, the grant-refusal negative
   fixture (explanation verbatim, capability named, host fallback), and the instance-start world check."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.build-guest :as guest]))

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
  (let [res (guest/run-action session-grant compile-action {"/ws/mini/leg.py" "x = 1"})]
    (is (= :guest (:route res)))
    (is (= {"/ws/mini/leg.pyc" "compiled:x = 1"} (:outputs res)))
    (is (contains? (:granted res) "wasi:filesystem/types"))
    (is (= ["fs"] (:host-ops res)))
    (is (= {:label "//mini/py:leg" :key "k-compile" :tier 1 :outcome :built :ms 0 :route :guest} (:log-row res)))))

(deftest in-guest-run-is-deterministic
  (let [in {"/ws/a.py" "a" "/ws/b.py" "b"}]
    (is (= (:outputs (guest/run-action session-grant compile-action in))
           (:outputs (guest/run-action session-grant compile-action in))))))

(deftest roots-restored-after-run
  (roots/bind-roots! nil)
  (guest/run-action session-grant compile-action {"/ws/a.py" "a"})
  (is (nil? cap/*roots*))
  (try (guest/run-action session-grant sockets-action {}) (catch :default e nil))
  (is (nil? cap/*roots*)))

(deftest tool-runs-under-its-instance-roots
  (let [seen (atom nil)
        act  (assoc compile-action :run (fn [r inputs] (reset! seen (roots/granted-caps cap/*roots*)) {}))]
    (guest/run-action session-grant act {})
    (is (= #{"wasi:filesystem/types" "wasi:filesystem/preopens"} @seen))))

(deftest grant-refusal-fixture-fails-naming-the-capability
  (let [msg  (thrown-msg #(guest/run-action session-grant sockets-action {}))
        data (thrown-data #(guest/run-action session-grant sockets-action {}))]
    (is (= verbatim msg))
    (is (= "grant-refusal" (:code data)))
    (is (= "wasi:sockets/tcp" (:capability data)))
    (is (= :session (:stage data)))
    (is (= "//mini/py:fetch" (:label data)))))

(deftest grant-refusal-falls-back-to-host-dispatch
  (let [calls (atom [])
        host  (fn [action inputs refusal] (swap! calls conj [(:label action) (:capability refusal)]) :host-built)
        res   (guest/run-action session-grant sockets-action {} {:host-dispatch host})]
    (is (= :host (:route res)))
    (is (= verbatim (:explanation res)))
    (is (= "wasi:sockets/tcp" (:capability res)))
    (is (= :host-built (:result res)))
    (is (= [["//mini/py:fetch" "wasi:sockets/tcp"]] @calls))))

(deftest refusal-names-the-capability-when-package-partly-granted
  (let [g   (assoc session-grant :random :system)
        act (assoc sockets-action :tool {:id :t :world #{"wasi:random/insecure-seed" "wasi:clocks/wall-clock"}})
        r   (guest/check-action (guest/session-roots (dissoc g :random)) act)]
    (is (= false (:ok r)))
    (is (= "wasi:random/insecure-seed" (:capability r)))
    (is (= "this action can't run in-guest: its tool needs wasi:random, session grant has none — dispatching to host Bazel"
           (:explanation r))))
  (let [r (guest/check-action (guest/session-roots session-grant)
                              (assoc sockets-action :tool {:id :t :world #{"wasi:cli/environment"}}))]
    (is (= "wasi:cli/environment" (:capability r)))
    (is (re-find #"its tool needs wasi:cli/environment, session grant has only wasi:cli/" (:explanation r)))))

(deftest action-grant-may-not-widen-the-session
  (let [act  (assoc compile-action :grant (assoc compile-grant :net {:tcp true}))
        data (thrown-data #(guest/run-action session-grant act {}))]
    (is (= "grant-refusal" (:code data)))
    (is (= :grant (:stage data)))
    (is (= "wasi:sockets/instance-network" (:capability data)))
    (is (= "this action can't run in-guest: its action grant needs wasi:sockets, session grant has none — dispatching to host Bazel"
           (:explanation data)))))

(deftest world-mismatch-caught-at-instance-start
  (let [ran  (atom false)
        act  (assoc compile-action :grant {} :run (fn [r inputs] (reset! ran true) {}))
        data (thrown-data #(guest/run-action session-grant act {}))]
    (is (= "world-mismatch" (:code data)))
    (is (= :instance (:stage data)))
    (is (= "wasi:filesystem/types" (:capability data)))
    (is (= false @ran))))

(deftest host-ops-are-grant-derived
  (is (= [] (guest/host-ops (guest/session-roots {}))))
  (is (= ["fs" "timer"] (guest/host-ops (guest/session-roots session-grant))))
  (is (= ["fetch" "fs" "net" "random" "timer"]
         (guest/host-ops (guest/session-roots (assoc session-grant :net {:tcp true} :http {:outgoing true} :random :system))))))
