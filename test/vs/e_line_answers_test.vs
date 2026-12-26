;; vs-test-timeout: 300
(ns e-line-answers-test
  "WHAT A `vs -e` LINE HAS DONE WHEN IT IS HANDED ON (2026-12-25): the ready evaluator may give a line to the compiler only while
   nothing of it has left the process, so each host call the loader binds says whether it changes something. The lines
   themselves, what each prints and how it ends, are asked by test/hosts/native/e_line_answers.vs on an installed pack."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

;; EVERY HOST CALL IS ONE OR THE OTHER. The table vs-load.c binds a program's calls from (WASI_FNS) gives each a kind: 'q', it
;; reads or asks the time, or 'e', its function says VS_EFFECT(). A call added without a kind, or called quiet without a line
;; here, is named by this test: what is not known to be harmless is an effect.
(def harmless
  #{"args_sizes_get" "args_get" "environ_sizes_get" "environ_get"   ;; the run's own arguments and environment
    "random_get" "clock_time_get" "poll_oneoff"                     ;; chance, the time, a wait
    "fd_fdstat_get" "fd_prestat_get" "fd_prestat_dir_name" "fd_filestat_get" "path_filestat_get" "fd_readdir"   ;; what a file is
    "fd_pread" "fd_seek" "fd_close"                                 ;; reading a file at a place, moving in it, letting go of it
    "proc_exit"})                                                   ;; the end itself

(deftest every-host-call-has-a-kind
  (let [c (slurp "src/engine/aot/vs-load.c")
        table (second (re-find #"(?s)static const binding WASI_FNS\[\] = \{\n(.*?)\n\};" c))
        rows (str/split-lines table)]
    (is (> (count rows) 20))
    (doseq [row rows]
      (let [[_ name fn kind] (re-find #"^\s*\{\"(\w+)\", \"[^\"]+\", \(void \*\) (\w+)(?:, '(\w)')?\}" row)
            body (second (re-find (re-pattern (str "(?s)\nstatic [a-z0-9_]+ " fn "\\([^)]*\\) \\{\n(.*?)\n\\}\n")) c))]
        (case kind
          "q" (do (is (contains? harmless name) (str name " is called quiet; is it?"))
                  (is (not (str/includes? (str body) "VS_EFFECT()")) name))
          "e" (is (str/includes? (str body) "VS_EFFECT()") (str name " has an effect and does not say so"))
          (is false (str "a host call of no kind: " row)))))
    (is (str/includes? c "|| (LINE && !WASI_FNS[k].kind) ? 0") "a call of no kind is not bound for a line")))
