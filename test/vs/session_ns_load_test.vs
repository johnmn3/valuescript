(ns session-ns-load-test
  (:require [clojure.test :refer [deftest is]]))

;; model-migration U2.4 R5: a top-level `ns` / `in-ns` marks the namespace its load is in — the analyzer adds
;; (vs.core/prog-h-ns-load! "<ns>" <aliases> <excludes> <refers> <onlys>) (analyzer.vs ns-load-form), so what reads it at run
;; time (read-string's `::k`, an alias's `::a/k`, resolve) reads it as Clojure's load binds *ns*. That call has five args.
;; MEASURED 2026-10-31 on the :redef image a63ab7aa: THE SESSION ran `(ns foo.bar …)` → `ran-trapped thrown … text=foo.bar`
;; and `(in-ns 'user)` → `text=user` — a loaded record's call of an image member by name with 4–6 args bound the template's
;; name-first u.f<n>, which read the callee's NAME from the first argument (boot.vs st_succ rebound u.d0–u.d3 only; the
;; producer fix rides Lane F's cut, Act 0's u.d4–u.d8 members). A linked program calls it directly and answers. This file is
;; a `vs test` file and is also sent through THE SESSION form by form (vs/toolchain/fast-loop's request seam).

(ns session-ns-load-a (:require [clojure.string :as s]))
(def own-kw (str (read-string "::k")))        ;; ::k reads in the namespace the load is in
(def alias-kw (str (read-string "::s/k")))    ;; an alias of this ns form's :require, read at run time
(defn up [x] (s/upper-case x))

(in-ns 'session-ns-load-test)
(def back-kw (str (read-string "::k")))       ;; in-ns back: the load is in this namespace again

(deftest a-top-level-ns-marks-its-load
  (is (= ":session-ns-load-a/k" session-ns-load-a/own-kw))
  (is (= ":clojure.string/k" session-ns-load-a/alias-kw))
  (is (= "ABC" (session-ns-load-a/up "abc"))))

(deftest a-top-level-in-ns-marks-its-load
  (is (= ":session-ns-load-test/k" back-kw)))
