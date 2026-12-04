(ns reader-analyzer-own-dir-test
  "T4.2 -- the REPL half of G4 (loading a program's own namespaces from its
   directory, simplified) (MISSING).

   Run via vs/test/reader-analyzer/run, which cds to a sandbox whose guest-/
   carries the fixture roots (RA_FIXTURE_ROOT, default \"ra-fixtures\"):
     <root>/with-vs/my/prog/util.vs     (ns my.prog.util) (defn hello [] \"hi\")
     <root>/with-cljs/my/prog/util.cljs   the same namespace as .cljs

   Step 1 is the REPL path: find-source (vs/src/vs/repl/session.vs) resolves
   the .vs file and the namespace loads and runs. Step 2 is the same
   namespace as .cljs: find-source tries .vs, .clj, .cljc and .cljs in that
   order (VSv1 loader.js:491-495), so it is found too. (Before L11 C16 it
   tried .vs, .cljc, .clj only, and step 2 failed.)

   (The assertions go through rs/find-source directly: a required namespace's
   defs persist in the evaluator across fresh sessions, so a require+call
   shape would false-pass once any earlier step had loaded the namespace.)

   Test plan: docs/test-plans/reader-analyzer-test-plan.md (G4, T4.2)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.repl.session :as rs]))

(def ^:private root
  ;; guest-relative: `vs test` forwards no env to the guest, so the fixture
  ;; root is a path against the guest's / (the working directory `vs test`
  ;; was invoked from). vs/test/reader-analyzer/run cds to a sandbox whose /
  ;; carries ra-fixtures/.
  "ra-fixtures")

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

(defn- fresh-install!
  "a fresh session on the classpath roots cp (the loaded set cleared too)"
  [cp]
  (rs/install! cp)
  (reset! rs/loaded #{})
  (reset! sess (rs/new-session)))

(deftest repl-own-dir-ns-loads
  (testing "T4.2 step 1: a .vs namespace on the classpath is found and loads (passes today)"
    (fresh-install! [(str root "/with-vs")])
    (is (some? (rs/find-source 'my.prog.util)) "find-source resolves the .vs file")
    (run1 "(require 'my.prog.util)")
    (is (= "\"hi\"" (run1 "(my.prog.util/hello)")))))

(deftest repl-cljs-extension-missing
  (testing "T4.2 step 2: the same namespace as .cljs is found too (VSv1)."
    (fresh-install! [(str root "/with-cljs")])
    (is (some? (rs/find-source 'my.prog.util))
        "find-source resolves the .cljs file")))
