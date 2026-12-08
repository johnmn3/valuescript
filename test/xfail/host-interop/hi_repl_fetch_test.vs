;; gaps: L15-C25 · constraints: L15/C25 (round-3 must-fix 2)
;; vs-test-timeout: 600
;; work: L15 host-interop · constraint: C25, REPL half (round-3 must-fix 2).
;; VSv1 citation: VSv1's vs.fetch (1b37d45e:src/vs/stdlib/fetch.js): an evaluated fetch is the compiled program's — with no host
;; serving the fetch family a call throws by name, "no host serves op family :fetch" (vs/docs/architecture.md §Host
;; capabilities). The form is built at run time, so the launcher's alias scan (vs-wasm-leg alias_libs) never sees it: the REPL
;; composes vs.fetch itself (src/vs/repl/embed.vs requires it).
;; RED until a builder carries boot.vs's link fix (L15 round 3, $lk_nameeq / $lk_core_serves): over an older link vs.fetch's
;; own `get` takes every bare `get` of the program (MEASURED on chain10's builder: a REPL-mode program requiring vs.fetch tripped
;; at load, `RUN-TRIP form 152 throw {:vs-type "java.lang.ClassCastException", :message "java.io.IOException"}`), so the launcher
;; leaves vs.fetch out (link_core_first) and the REPL answers "Unable to resolve symbol: vs.fetch/fetch in this context".
(ns ^{:vs/repl true} hi-repl-fetch-test
  "L15 C25: fetch at the REPL is vs.fetch's."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [g] (try (g) (catch :default e [:threw (ex-message e)])))
(defn- ev [s] (caught (fn [] (eval (read-string s)))))

(deftest hi-c25-fetch-on-the-repl-path
  (testing "an evaluated js/fetch is vs.fetch/fetch: with no host, the named refusal"
    (is (= [:threw "no host serves op family :fetch"] (ev "(js/fetch \"http://127.0.0.1:9/\")"))))
  (testing "vs.fetch's own names, evaluated"
    (is (= [:threw "no host serves op family :fetch"] (ev "(vs.fetch/fetch \"http://127.0.0.1:9/\" {:method \"HEAD\"})")))
    (is (= [:threw "no host serves op family :fetch"] (ev "(vs.fetch/get \"http://127.0.0.1:9/\")")))
    (is (= [:threw "no host serves op family :fetch"] (ev "(vs.fetch/post \"http://127.0.0.1:9/\" \"x\")"))))
  (testing "vs.fetch's `get` takes no other namespace's `get`: the core's, compiled and evaluated"
    (is (= 1 (get {:a 1} :a)))
    (is (= 1 (:a {:a 1})))
    (is (= 1 (ev "(get {:a 1} :a)")))))
