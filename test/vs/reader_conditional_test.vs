(ns reader-conditional-test
  "G2 — reader-conditional features moved :cljs -> :clj (CORRECTNESS).

   the ruling (Oct 11 2026) supersedes VSv1 semantics: .vs/.clj/.cljc
   files get :clj reader features (Clojure semantics, prefer CLJ when easy);
   only .cljs files and the #vs/dialect "cljs" directive select :cljs.
   In vs/src/vs/reader.vs, rc-feature? (:1471) answers true for \"clj\"
   unconditionally in :allow mode and, in compiler mode, for the file's
   dialect (rc-dialect, default \"clj\" — reader.vs:301-310, :357).

   The forms below are read at COMPILE time of this file, exactly as
   `vs run` reads its file (vs/src/vs/reader.vs vs-read-reader-conditional,
   :370). They assert the :clj selection.

   T2.5 (the #vs/dialect guard: #vs/dialect "cljs" still selects :cljs)
   is a CLI case in vs/test/reader-analyzer/run — the directive must head
   its own file.

   Test plan: docs/test-plans/reader-analyzer-test-plan.md (G2, T2.1-T2.4)."
  (:require [clojure.test :refer [deftest is testing]]))

;; Read when this file is compiled: T2.1's, T2.2's and T2.3's subjects.
(def cond-basic #?(:cljs :cljs-branch :clj :clj-branch))
(def cond-default #?(:cljs :cljs-branch :default :default-branch))
(def cond-spliced [#?@(:cljs [1 2] :clj [3])])

(deftest reader-cond-clj-branch-selected
  (testing "T2.1: #?(:cljs a :clj b) in a clj-dialect file reads b (the ruling)"
    (is (= :clj-branch cond-basic))))

(deftest reader-cond-default-fallback
  (testing "T2.2: #?(:cljs a :default b) reads b (:cljs does not match :clj features)"
    (is (= :default-branch cond-default))))

(deftest reader-cond-splicing-select
  (testing "T2.3: #?@ splicing follows the same feature selection (:clj branch spliced)"
    (is (= [3] cond-spliced))))

(deftest reader-cond-runtime-read-allow
  (testing "T2.4: a run-time read with :read-cond :allow selects :clj (Clojure LispReader semantics)"
    (is (= 2 (read-string {:read-cond :allow} "#?(:cljs 1 :clj 2)")))))
