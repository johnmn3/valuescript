;; vs-test-timeout: 180
(ns build-engine-real-keys-test
  "Engine B keys over the REAL test/fixtures/build/mini files (not the
   SYNTHETIC placeholder digests \"core-1\"/\"app-1\" used in
   build_engine_test.vs). unit-digest of each file's bytes, then
   vs.build-engine key-inputs with the VS-leg set-action fields, hashed
   by W1-B action-key. Expected: mini.core 685f3ee9… (Coordinator 12:20 ET), mini.app a0338f80…,
   mini.unused 7a083cd9… (re-derived 2026-12-12 when the fixture left the language marker, UN N.4.6:
   the published 4df24fa7… / afce5592… were keys of the marked text). New namespace: no records."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.build-engine :as eng]
            [vs.toolchain.build-keys :as bk]))

(def want-core "685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379")
(def want-app  "a0338f801061911b3cc0b36b4492302ffad8af5a3cf268d0865aa7aac5fd3c03")
(def want-unused "7a083cd9f25dbf0abe58a60b89ec0a72592dc2876c4f3349e5b6f5955a84e0c1")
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
  (bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [(bk/bytes-digest (read-text path))]}))

(defn- vs-leg [rel]
  {:rule rule :tool tool :cmd ["vs-leg" rel] :env {} :grant nil})

(defn- real-mini-graph []
  (let [core-d (unit-digest-of "test/fixtures/build/mini/src/mini/core.cljc")
        app-d  (unit-digest-of "test/fixtures/build/mini/src/mini/app.vs")
        unused-d (unit-digest-of "test/fixtures/build/mini/src/mini/unused.vs")]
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

(deftest set-action-reaches-the-key
  (testing "nil action fields (the synthetic tests' shape) do not produce the published real-fixture keys"
    (let [g  (real-mini-graph)
          g0 (-> (eng/empty-graph)
                 (eng/add-unit 'mini.core :ns)
                 (eng/set-digest 'mini.core (get-in g [:units 'mini.core :digest])))
          k-nil (:key (eng/plan-entry g0 'mini.core))
          k-leg (:key (eng/plan-entry g 'mini.core))]
      (is (not= k-nil k-leg))
      (is (not= want-core k-nil))
      (is (= want-core k-leg))))
  (testing "engine B's action keys over the real fixture files match the published table"
    (let [g  (real-mini-graph)
          pc (eng/plan-entry g 'mini.core)
          pa (eng/plan-entry g 'mini.app)
          pu (eng/plan-entry g 'mini.unused)
          core-d (get-in g [:units 'mini.core :digest])
          app-d  (get-in g [:units 'mini.app :digest])
          unused-d (get-in g [:units 'mini.unused :digest])]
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
