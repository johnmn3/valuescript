;; vs-test-timeout: 900 — MEASURED 2026-12-08 on pair 0d6e0e4e0ee, --jobs 1: compile ~165 s, run step ~405 s (the program alone, without vs.thread, runs in 1 ms: the step composes vs.thread); timed out at the 60 s default; 5/5 at 600
;; core_name_value_test.vs — a bare clojure.core name read AS A VALUE in one namespace is clojure.core's, whatever
;; another namespace of the program defines under the same name.
;;
;; The defect (2026-12-08, net-tree lane): the analyzer reads a core name bare (analyzer.vs vs-analyze-symbol, the
;; core-var? arm); a value read of it goes to the kernel's leg:host.var-or-fn-value (program_runtime.vs var_or_fnval →
;; var_lookup), whose unqualified miss takes vars.vs vr-get-tail: the first registered LANGUAGE-namespace var ("vs." or
;; "clojure.") whose name ends in /<bare>, cached under the bare name. vs.thread defines deref, promise, deliver,
;; realized?, future-done? … (eve.thread's), so a program that requires it anywhere read `future-done?` as eve.thread's
;; in every namespace. MEASURED (probe pair a3acd7b36129c1e8, vs.base.net.tree's `(filterv future-done? …)`):
;; "No implementation of method: :-entry of protocol: #'eve.thread.future/IFuture found for class:
;; java.util.concurrent.FutureTask". A call (head position) was never affected: it reaches the core row directly.
;; The fix: var_lookup takes no tail answer for a roster name ($iscv) and caches none (program_runtime.vs).
(ns core-name-value-b
  "the other namespace: it requires vs.thread, which defines core names of its own"
  (:require [vs.thread]))

(ns core-name-value-test
  "this namespace requires nothing thread-related"
  (:require [clojure.test :refer [deftest is testing]]))

(deftest a-bare-core-name-read-as-a-value-is-the-cores
  (let [f (future 42)
        p (promise)]
    (deref f)
    (deliver p 7)
    (testing "as a call: the core row"
      (is (true? (future-done? f)))
      (is (true? (realized? p))))
    (testing "as a value: still clojure.core's, not vs.thread's (eve.thread's) of the same name"
      (is (= [true] (mapv future-done? [f])))
      (is (= [true] (mapv realized? [p])))
      (is (= [42 7] (mapv deref [f p]))))))
