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
