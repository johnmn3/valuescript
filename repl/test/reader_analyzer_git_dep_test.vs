(ns reader-analyzer-git-dep-test
  "T5.2 (guard) — the REPL half of G5 (git coordinate requires are parsed but
   dead) (MISSING).

   Run via vs/test/reader-analyzer/run with VS_REPL_ROOT=ra-fixtures/git-proj
   (guest-relative), whose deps.edn names a git dep the Clojure CLI never
   fetched:
     {:deps {acme/lib {:git/url \"https://github.com/acme/lib\" :git/sha \"deadbee\"}}}

   project-classpath -> deps-paths -> git-src (vs/src/vs/repl/session.vs:893-907)
   names the dep in `unfetched` (:890) instead of silently missing it, and
   load-ns! throws \"Could not locate ... git deps not fetched (run the Clojure
   CLI once to fetch them): acme/lib@deadbee\" (:218-222).

   This PASSES today and must keep passing: it pins the intended VSv2 contract
   (name, never silently miss). The missing feature itself is the fetch.

   Test plan: docs/test-plans/reader-analyzer-test-plan.md (G5, T5.2)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.repl.session :as rs]))

(def ^:private sess (atom (rs/new-session)))

(defn- run-all
  "evaluates text in the test session -> the results (maps)"
  [text]
  (let [[s2 rs] (rs/eval-input @sess "t" text (fn [_] nil))]
    (reset! sess s2)
    rs))

(defn- run1
  "evaluates text -> the printed result of its last form (an error as its message)"
  [text]
  (let [r (last (run-all text))] (or (:error r) (:printed r))))

(def ^:private repl-root (System/getenv "VS_REPL_ROOT"))

;; Without VS_REPL_ROOT in the guest env (plain `vs test` forwards no env;
;; vs/test/reader-analyzer/run supplies it via wasmtime --env, as vs-repl's
;; guest_env does), project-classpath sees no project: skip politely instead
;; of failing on the missing fixture.
(deftest git-dep-repl-unfetched-named
  (if (nil? repl-root)
    (do (println "SKIP: VS_REPL_ROOT not in guest env -- run via vs/test/reader-analyzer/run")
        (is true "skipped"))
    (testing "T5.2 (guard): an unfetched git dep is named — in the require's error and in unfetched"
    (rs/install! (rs/project-classpath))
    (reset! rs/loaded #{})
    (reset! sess (rs/new-session))
    (let [err (run1 "(require 'acme.lib.core)")]
      (is (str/includes? err "Could not locate")
          "the require throws instead of silently missing")
      (is (str/includes? err "acme/lib@deadbee")
          "the error names the unfetched dep")
      (is (str/includes? err "git deps not fetched")
          "the error says why, and what to run"))
    (is (some #(= ["acme/lib" "deadbee"] %) @rs/unfetched)
        "unfetched records [lib sha]"))))
