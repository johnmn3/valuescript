;; gaps: L15-R3-MF2 · constraints: L15 round-3 must-fix 2
;; work: L15 host-interop · round-3 must-fix 2, the producer of the vs.fetch REPL trip (THE LINK, boot.vs $lk_nameeq /
;; $lk_core_serves); the L15 plan §6 round-3 record.
;; Clojure citation: a namespace's own def of a core name — `(ns vs.fetch (:refer-clojure :exclude [get])) (defn get …)` — is
;; that namespace's var, reached by its qualified name; a bare `get` in every other namespace is clojure.core/get (the
;; namespace's refer of clojure.core; Compiler.resolveIn).
;; RED until a builder carries the link fix: over chain10's builder a `vs.` namespace's def of a core name takes the bare name
;; program-wide — requiring vs.fetch with vs.interop trips at load (MEASURED: `(ns m1 (:require [vs.fetch] [vs.interop :as i]))`
;; -> `RUN-TRIP form 156 throw {:vs-type "java.lang.ClassCastException", :message "java.lang.Object"}`: vs.interop's
;; register-class! ran vs.fetch/get, whose (assoc init :method "GET") refused a string). The compiled-path rows u_corevs /
;; u_coreuser of vs/test/host-exception/run hold the same rule for a `vs.` and a `user` def.
(ns hi-lib-core-name-test
  "L15 round 3: a library's def of a core name is its own, never the program's bare name."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.fetch :as f]
            [vs.interop :as i]))

(deftest hi-l15r3-a-library-core-name-stays-its-own
  (testing "beside vs.fetch, get / keyword invoke / clojure.core/get are the core's"
    (is (= 1 (get {:a 1} :a)))
    (is (= 1 (:a {:a 1})))
    (is (= 1 (clojure.core/get {:a 1} :a)))
    (is (= :d (get {} :a :d))))
  (testing "vs.interop, composed with vs.fetch, registers a class: its own `get` is the core's"
    (is (= {:vs-type "java.lang.Class" :name "hi-l15-probe"}
           (i/register-class! "hi-l15-probe" {:super "java.lang.Object" :interfaces []}))))
  (testing "vs.fetch/get is still VSv1's GET: with no host, refused by name"
    (is (= "no host serves op family :fetch" (try (f/get "http://127.0.0.1:9/") (catch :default e (ex-message e)))))))
