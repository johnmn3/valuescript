;; vs-test-timeout: 600
(ns hydrate-prepare-test
  "`vs hydrate` re-prepares the -e evaluator. MEASURED 2026-12-13 at 3298335813a, a fresh clone, empty caches: the install's
   prepare (vs.c prepare, once per unpacked pack) publishes the -e snapshot at the FIRST launch, and `vs hydrate` then writes
   <cache>/vs/release/delta.forms, whose size and mtime are part of the snapshot's key (vs.c snap_key_deltas). The prepared
   snapshot is orphaned, so the first `vs -e` after a hydrate runs on the packed interpreter (median 134 ms, p90 137 ms over 20
   fresh processes, load1 2.6) and builds a new snapshot behind it; with the evaluator prepared again after the hydrate the first
   -e is 18 ms (median of 14). `vs upgrade` prepares after its hydrate itself (vs.c); a hydrate it runs is not prepared twice."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main :as main]
            [vs.main.compose :as c]
            [vs.main.run :as run]))

(def ctx (c/with-env (main/context "/the/tree" "/" {}) "HOME" "/h"))

(deftest a-standalone-hydrate-prepares-the-evaluator
  (let [p (run/hydrate-prepare-plan ctx)]
    (testing "the install's own prepare step 1: -e (+ 1 2) under VS_E_SNAP_SYNC=1 and VS_E_TIER=0, through this tree's bin/vs"
      (is (= ["/the/tree/bin/vs" "-e" "(+ 1 2)"] (:argv p)))
      (is (= {"VS_E_SNAP_SYNC" "1" "VS_E_TIER" "0"} (:env p))))))

(deftest nothing-to-prepare-when-it-is-not-wanted
  (testing "vs upgrade prepares after its hydrate (VS_UPGRADE_HYDRATE marks that hydrate), so it is not prepared twice"
    (is (nil? (run/hydrate-prepare-plan (c/with-env ctx "VS_UPGRADE_HYDRATE" "1")))))
  (testing "VS_E_SNAP=0 turns the snapshot off, so there is nothing to prepare"
    (is (nil? (run/hydrate-prepare-plan (c/with-env ctx "VS_E_SNAP" "0")))))
  (testing "any other VS_E_SNAP value still prepares"
    (is (some? (run/hydrate-prepare-plan (c/with-env ctx "VS_E_SNAP" "1"))))))
