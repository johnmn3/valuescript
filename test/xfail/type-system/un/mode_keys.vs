(ns vs.test.un-mode-keys
  "mode-keys <vsroot> <absolute scratch-dir> — THE OVERFLOW MODE IS THE COMMAND LINE'S, AND IT IS A KEY (type-system unit
   N; docs/type-system/UN-one-number-system.md §2.4a; John 2026-12-11: `--long-overflow wrap|throw` is a compile-time
   flag; the coordinator's correction of 2026-12-11: the flag decides the mode, never program text).
   Three things are measured by running `bin/vs` as a user does, each child through vs.host proc-run:
   1. THE SAME DEFINITION, TWO MODES, TWO ANSWERS, TWO ENTRIES. One file, `(defn f [x] (+ x 1))` asked at
      Long/MAX_VALUE, is run in wrap, then throw, then wrap, then throw. Wrap answers -9223372036854775808 both times
      and throw answers `long overflow` both times: the second run of each mode is served from that mode's own entry and
      never from the other's (a definition compiled under one mode served under the other would answer the other
      mode's line). The file then has two records trees under <cache>/vs/run-records, one a mode (run.vs
      run-incremental keys the tree by the mode).
   2. -e FOLLOWS THE FLAG TOO, and the default after a throw line is still wrap (no state outlives the request).
   3. NO PROGRAM TEXT SETS THE MODE. The form an early build read, (--vs-long-overflow \"throw\"), is a compile error
      that names the flag: first in a file, nested in a definition, and as a -e form. None of the three prints an
      answer.
   One TSV line a check: label, exit, verdict. Exit 0 when every check holds, 1 otherwise. The files are written in a
   fresh directory under <scratch> (mktemp -d), so the trees counted are this run's.
   Run under a host that serves vs.host's :proc family, on the pair under test:
     bin/vs compile test/xfail/type-system/un/mode_keys.vs -o <scratch>/mode_keys.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ <scratch>/mode_keys.wasm <vsroot> <scratch>
   No bash, no python. It moves to test/ beside test/vs-e-new when the pair that carries the mode lands."
  (:require [clojure.string :as str]
            [vs.host :as h]))

(def MIN "-9223372036854775808")

(defn- vs!
  "`<vsroot>/bin/vs <words…>` -> {:exit :out :err}, the two streams trimmed"
  [vsroot words]
  (let [r (h/proc-run (into [(str vsroot "/bin/vs")] words) {:in :null :out :capture :err :capture})]
    {:exit (:exit r) :out (str/trim (str (:out r))) :err (str/trim (str (:err r)))}))

(defn- row! [label r ok]
  (println (str/join "\t" [label (:exit r) (if ok "ok" (str "WRONG out=" (pr-str (:out r)) " err=" (pr-str (:err r))))]))
  ok)

(defn- names-in [dir]
  (let [r (h/proc-run ["ls" dir] {:in :null :out :capture :err :null})]
    (if (= 0 (:exit r)) (vec (remove (fn [l] (= l "")) (str/split-lines (str (:out r))))) [])))

(defn- trees-of
  "the run-records trees that hold `file` (an absolute path): one a key (run.vs run-incremental, <cache>/vs/run-records/
   <key>/<the path, / as %>)"
  [file]
  (let [cache (or (System/getenv "XDG_CACHE_HOME") (str (or (System/getenv "HOME") "") "/.cache"))
        root (str cache "/vs/run-records")
        enc (str/replace file "/" "%")]
    (vec (filter (fn [k] (some (fn [n] (= n enc)) (names-in (str root "/" k)))) (names-in root)))))

(defn run [[vsroot scratch]]
  (if (or (nil? vsroot) (nil? scratch) (not (str/starts-with? scratch "/")))
    (do (println "usage: mode-keys <vsroot> <absolute scratch-dir>") 2)
    (let [;; a directory no earlier run of this program used: the file's trees are this run's
          dir (let [r (h/proc-run ["mktemp" "-d" (str scratch "/mk.XXXXXX")] {:in :null :out :capture :err :null})]
                (str/trim (str (:out r))))
          m (str dir "/m.vs")
          d1 (str dir "/d1.vs")
          d2 (str dir "/d2.vs")
          body (str "(defn f [x] (+ x 1))\n"
                    "(println (try (f 9223372036854775807) (catch :default e (ex-message e))))\n")
          _ (spit m body)
          _ (spit d1 (str "(--vs-long-overflow \"throw\")\n" body))
          _ (spit d2 (str "(defn g [x] (--vs-long-overflow \"throw\") (+ x 1))\n"
                          "(println (try (g 9223372036854775807) (catch :default e (ex-message e))))\n"))
          e-form "(+ 9223372036854775807 (count [1]))"
          wrap? (fn [r] (and (= 0 (:exit r)) (= MIN (:out r))))
          throw? (fn [r] (and (= "long overflow" (:out r)) (= 0 (:exit r))))
          e-throw? (fn [r] (and (not= 0 (:exit r)) (str/includes? (:err r) "long overflow") (not (str/includes? (:out r) MIN))))
          refused? (fn [r] (and (not= 0 (:exit r)) (str/includes? (:err r) "--long-overflow")
                                (not (str/includes? (:out r) MIN)) (not (str/includes? (:out r) "long overflow"))))
          checks [(let [r (vs! vsroot ["run" m])] (row! "run wrap (first)" r (wrap? r)))
                  (let [r (vs! vsroot ["run" "--long-overflow" "throw" m])] (row! "run throw (first)" r (throw? r)))
                  (let [r (vs! vsroot ["run" m])] (row! "run wrap (again, after throw)" r (wrap? r)))
                  (let [r (vs! vsroot ["run" "--long-overflow" "throw" m])] (row! "run throw (again, after wrap)" r (throw? r)))
                  (let [r (vs! vsroot ["run" "--long-overflow" "wrap" m])] (row! "run --long-overflow wrap" r (wrap? r)))
                  (let [ts (trees-of m)
                        ok (= 2 (count ts))]
                    (println (str/join "\t" ["records trees of the file" (count ts) (if ok "ok" (str "WRONG want 2, got " (pr-str ts)))]))
                    ok)
                  (let [r (vs! vsroot ["-e" e-form])] (row! "-e wrap" r (wrap? r)))
                  (let [r (vs! vsroot ["-e" e-form "--long-overflow" "throw"])] (row! "-e throw" r (e-throw? r)))
                  (let [r (vs! vsroot ["-e" e-form])] (row! "-e wrap (after throw)" r (wrap? r)))
                  (let [r (vs! vsroot ["run" d1])] (row! "the form first in a file: refused" r (refused? r)))
                  (let [r (vs! vsroot ["run" d2])] (row! "the form in a definition: refused" r (refused? r)))
                  (let [r (vs! vsroot ["run" "--long-overflow" "throw" d1])]
                    (row! "the form first, under the flag: refused" r (refused? r)))
                  (let [r (vs! vsroot ["-e" "(do (--vs-long-overflow \"throw\") (+ 9223372036854775807 (count [1])))"])]
                    (row! "the form in a -e line: refused" r (refused? r)))]
          n (count (filter true? checks))]
      (println (str "MODE-KEYS: " (if (= n (count checks)) "PASS" "FAIL") " " n "/" (count checks)))
      (if (= n (count checks)) 0 1))))

(System/exit (run (vec *command-line-args*)))
