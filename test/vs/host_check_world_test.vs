;; vs-test-timeout: 300
;; Why (MEASURED 2026-12-13 ET, VS_AOT_JOBS=1): the seven deftests below run in 19 ms in-process. The time is the file's build (the
;; namespaces it pulls in: vs.host, vs.host.roots, the carriers, vs.cap, the json codec): 104 s compile + native object on an
;; empty VS_AOT_CACHE under `vs run`, 4.7 s warm. With the pinned native engine `vs test` passes it at the default bound, cold
;; (66 s wall). On a box with no engine pack (no token: the fetch 404s and the runner falls back to the interpreter tier) it read
;; FAIL(timeout 60s) twice (11:22, 11:25 AM ET). The marker raises this file's run bound only; the global stays 60 s and no
;; assertion changed.
(ns host-check-world-test
  "Phase 1 W1: vs.host/check-world! is fed by VS_HOST_OPS and takes the
   instantiation grant as an explicit argument so W4-D can call it
   without first binding vs.cap/*roots* (IMPL-PLAN section 8.2)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host :as host]
            [vs.host.roots :as roots]))

(defn- thrown-data [f]
  (try (f) :no-throw (catch :default e (ex-data e))))

(defn- thrown-msg [f]
  (try (f) :no-throw (catch :default e (ex-message e))))

(def sample-grant
  {:dirs {"/host/data" {:guest "/data" :perms :read}}
   :env {"APP" "1"}
   :net {:tcp true}
   :http {:outgoing true}
   :stdio :inherit
   :clock :system
   :random :system})

(deftest as-roots-coerces-a-grant-map
  (testing "a grant map becomes a Roots record"
    (let [r (roots/as-roots sample-grant)]
      (is (roots/roots-record? r))
      (is (some? (:preopens r)))
      (is (some? (:wall-clock r)))
      (is (some? (:network r)))))
  (testing "a Roots is returned as-is"
    (let [r (roots/roots-from-grant sample-grant :wasi)]
      (is (identical? r (roots/as-roots r)))))
  (testing "nil stays nil"
    (is (nil? (roots/as-roots nil)))))

(deftest check-world-takes-an-explicit-grant
  (testing "W4-D path: pass the grant, do not bind *roots* first"
    (roots/bind-roots! nil)
    (let [have (host/check-world! #{:fs :timer :random :fetch :net}
                                  sample-grant
                                  #{:opfs :timer :random :fetch :net})]
      (is (contains? have "wasi:filesystem/types"))
      (is (contains? have "wasi:clocks/wall-clock"))
      (is (contains? have "wasi:http/outgoing-handler"))
      (is (nil? cap/*roots*))))
  (testing "a Roots record is also accepted as the grant"
    (let [r (roots/roots-from-grant {:clock :system} :wasi)
          have (host/check-world! #{:timer} r #{:timer})]
      (is (contains? have "wasi:clocks/wall-clock")))))

(deftest g9-the-world-check-is-not-opt-in
  ;; release gate G9 (docs/release-model-PLAN.md §11.2): the program never calls startup! or check-world! here; its op
  ;; families are checked against the bound Roots at the op (require-family!, the one door every op passes).
  ;; Before (main 3298335813): require-family! read the announcement only, so :fetch passed an announced-but-ungranted run.
  (try
    (testing "Roots bound, no startup!: an announced family the grant does not hold is refused at its first op"
      (roots/bind-roots! (roots/roots-from-grant {:clock :system} :wasi))
      (reset! host/-served #{:fetch :timer})
      (let [d (thrown-data (fn [] (host/require-family! :fetch)))]
        (is (= "missing-grant" (:code d)))
        (is (= "wasi:http/types" (:capability d))))
      (is (re-find #"program requires :fetch \(wasi:http/types\)" (str (thrown-msg (fn [] (host/require-family! :fetch)))))))
    (testing "a family the grant holds passes"
      (is (nil? (host/require-family! :timer))))
    (testing "a new grant is checked anew (the per-grant memo is keyed by the Roots bound)"
      (roots/bind-roots! (roots/roots-from-grant {:http {:outgoing true}} :wasi))
      (is (nil? (host/require-family! :fetch)))
      (roots/bind-roots! (roots/roots-from-grant {:clock :system} :wasi))
      (is (= "missing-grant" (:code (thrown-data (fn [] (host/require-family! :fetch)))))))
    (testing "vs.cap/*roots* before any bind holds its docstring (a String, MEASURED 2026-12-13): not a grant, the announcement decides"
      (roots/bind-roots! "not a roots record")
      (is (nil? (host/require-family! :fetch))))
    (testing "no Roots bound: the announcement decides, as before"
      (roots/bind-roots! nil)
      (is (nil? (host/require-family! :fetch)))
      (is (= "not-served" (:code (thrown-data (fn [] (host/require-family! :kv)))))))
    (finally
      (roots/bind-roots! nil)
      (reset! host/-served nil))))

(deftest check-world-fails-when-the-grant-is-missing-a-capability
  (roots/bind-roots! nil)
  (let [msg (thrown-msg (fn [] (host/check-world! #{:fs} {:clock :system} #{})))
        data (thrown-data (fn [] (host/check-world! #{:fs} {:clock :system} #{})))]
    (is (re-find #"program requires :fs \(wasi:filesystem/types\)" msg))
    (is (= "wasi:filesystem/types" (:capability data)))
    (is (= "missing-grant" (:code data)))
    (is (nil? cap/*roots*))))

(deftest check-world-two-arity-defaults-served-to-VS_HOST_OPS
  (testing "under vs test, (served) is empty, so only the grant is checked"
    (is (= #{} (host/served)))
    (let [have (host/check-world! #{:timer} {:clock :system})]
      (is (contains? have "wasi:clocks/wall-clock")))))

(deftest check-world-enforces-the-runtime-ceiling
  (testing "grant has :fs but the host does not serve it"
    (let [data (thrown-data
                (fn [] (host/check-world! #{:fs} sample-grant #{:fetch})))]
      (is (= "not-served" (:code data)))
      (is (= #{:fetch} (:served-ops data)))))
  (testing ":opfs on the host satisfies a required :fs"
    (let [have (host/check-world! #{:fs} sample-grant #{:opfs})]
      (is (contains? have "wasi:filesystem/types"))))
  (testing "H5: an announcement of `fs` serves nothing (no host serves file ops as frames; none announces it)"
    (is (= "not-served" (:code (thrown-data (fn [] (host/check-world! #{:fs} sample-grant #{:fs :timer})))))))
  (testing "H5: a grant's :dirs are never announced as `fs`"
    (is (not (contains? (set (host/grant-ops (roots/roots-from-grant sample-grant :wasi))) "fs")))))

(deftest check-world-one-arity-uses-bound-roots
  (roots/bind-roots! (roots/roots-from-grant {:clock :system} :wasi))
  (let [have (host/check-world! #{:timer})]
    (is (contains? have "wasi:clocks/wall-clock")))
  (roots/bind-roots! nil)
  (let [data (thrown-data (fn [] (host/check-world! #{:timer})))]
    (is (= "missing-grant" (:code data)))))
