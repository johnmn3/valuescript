;; vs-test-timeout: 180
(ns w3-fixture-keys-test
  "Wave-3 fixture: engine B's action keys over the REAL files in
   test-fixtures/build/mini — unit-digest of each file's bytes, then
   vs.build-engine key-inputs with the VS-leg set-action fields, hashed
   by W1-B action-key. These are the published engine B keys (Coordinator
   12:20 ET / ENGINE-B-key-table.edn): mini.core 685f3ee9…, mini.app
   4df24fa7…, mini.unused afce5592…. The Wave-2 synthetic keys 54dd4395…
   / 82f95ed6… came from placeholder digests \"core-1\"/\"app-1\" with
   nil :rule/:tool/:cmd; they are not the fixture's keys and are not
   asserted here. Engine A (rules_vs / host Bazel) is not reachable on
   this box. New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.build-engine :as eng]
            [vs.toolchain.build-keys :as bk]))

(def want-core "685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379")
(def want-app  "4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970")
(def want-unused "afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b")
(def synth-core "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb")
(def synth-app  "82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0")

(def rule :vs.build/vs-leg-1)
(def tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"})

(defn- read-text
  "the file at p as a string, or nil if it is missing"
  [p]
  (let [r (wasi/path-read p)]
    (if (number? r) nil r)))

(defn- unit-digest-of
  "W1-B unit-digest of one source file's bytes (records empty, sister :vs, kind :ns)"
  [path]
  (let [src (read-text path)]
    (bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [(bk/bytes-digest src)]})))

(defn- vs-leg
  "the VS-leg set-action fields; <rel> is the project-relative src path (cmd is part of the key)"
  [rel]
  {:rule rule :tool tool :cmd ["vs-leg" rel] :env {} :grant nil})

(defn- real-mini-graph
  "engine B graph over the real test-fixtures/build/mini VS sources, action fields set"
  []
  (let [core-d (unit-digest-of "test-fixtures/build/mini/src/mini/core.cljc")
        app-d  (unit-digest-of "test-fixtures/build/mini/src/mini/app.vs")
        unused-d (unit-digest-of "test-fixtures/build/mini/src/mini/unused.vs")]
    (-> (eng/empty-graph)
        (eng/add-unit 'mini.core :ns)
        (eng/add-unit 'mini.app :ns)
        (eng/add-unit 'mini.unused :ns)
        (eng/add-dep 'mini.app 'mini.core)
        (eng/set-digest 'mini.core core-d)
        (eng/set-digest 'mini.app app-d)
        (eng/set-digest 'mini.unused unused-d)
        (eng/set-action 'mini.core (vs-leg "src/mini/core.cljc"))
        (eng/set-action 'mini.app (vs-leg "src/mini/app.vs"))
        (eng/set-action 'mini.unused (vs-leg "src/mini/unused.vs")))))

(deftest engine-b-keys-for-real-mini
  (testing "engine B's action keys over the real fixture files match the published table"
    (let [g  (real-mini-graph)
          pc (eng/plan-entry g 'mini.core)
          pa (eng/plan-entry g 'mini.app)
          pu (eng/plan-entry g 'mini.unused)
          core-d (get-in g [:units 'mini.core :digest])
          app-d  (get-in g [:units 'mini.app :digest])
          unused-d (get-in g [:units 'mini.unused :digest])]
      (is (= 64 (count core-d)))
      (is (= 64 (count app-d)))
      (is (= 64 (count unused-d)))
      (is (not= "core-1" core-d))
      (is (not= "app-1" app-d))
      (is (= [core-d] (get-in pc [:key-inputs :inputs])))
      (is (= [core-d app-d] (get-in pa [:key-inputs :inputs])))
      (is (= [unused-d] (get-in pu [:key-inputs :inputs])))
      (is (= :vs.build/vs-leg-1 (get-in pc [:key-inputs :rule])))
      (is (= ["vs-leg" "src/mini/core.cljc"] (get-in pc [:key-inputs :cmd])))
      (is (= want-core (:key pc)))
      (is (= want-app (:key pa)))
      (is (= want-unused (:key pu)))
      (is (not= synth-core (:key pc)))
      (is (not= synth-app (:key pa))))))
