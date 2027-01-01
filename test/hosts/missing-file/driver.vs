(ns missing-file.driver
  "A required file that is not there: `vs run` names it and ends 75 before it compiles anything, on a first start and after
   the file was deleted, when its records are still kept (src/vs/main/run.vs located).
   Run: bin/vs run test/hosts/missing-file/driver.vs

   MEASURED before (2026-12-28): exit 1, \"Attempting to call unbound fn: #'k.c/u\"."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir (str "build/missing-file-" (System/currentTimeMillis)))
(def bad (atom 0))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(defn row [f ns who] (str "X 2 0 0 Could not locate " f ".vs, " f ".clj, " f ".cljc or " f ".cljs on the library roots: no source for namespace " ns " (required by " who ")"))
(defn check! [what main exit said]
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/" main)] {:in :null :out :capture :err :capture})
        ok? (and (= exit (:exit r)) (if (= exit 0) (= said (str/trim (:out r))) (and (= "" (:out r)) (str/includes? (:err r) said))))]
    (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": exit " (:exit r) " " (:out r) (:err r)))))
    (when-not ok? (swap! bad inc))))
(def m "(ns m (:require [k.c :as c]))\n(println (c/u 1))\n")
(def c "(ns k.c)\n(defn u [x] (inc x))\n")

(put! "m.vs" m)
(check! "a first start" "m.vs" 75 (row "k/c" "k.c" "m.vs"))
(put! "k/c.clj" c)
(check! "the file is there" "m.vs" 0 "2")
(check! "a second start" "m.vs" 0 "2")
(fs/unlink (str dir "/k/c.clj"))
(check! "the file is deleted" "m.vs" 75 (row "k/c" "k.c" "m.vs"))
(put! "k/c.clj" (str/replace c "(ns k.c)" "(ns k.c (:require [k.d]))"))
(check! "a required file's" "m.vs" 75 (row "k/d" "k.d" "c.clj"))
(put! "k/c.clj" c)
(check! "the file is back" "m.vs" 0 "2")
(put! "m.vs" "(ns m (:require [k.a] [k.i :as i]))\n(println (i/u 1))\n")
(put! "k/a.clj" "(ns k.a)\n(in-ns 'k.i)\n(clojure.core/refer-clojure)\n(defn u [x] (+ x 2))\n")
(check! "a namespace another file makes" "m.vs" 0 "3")
;; an alias alone loads nothing, so no file is missing. What ::z/u reads as is the compiler's (vs.analyzer-scope parse-require,
;; which does not read :as-alias yet: "Invalid token: ::z/u", 2027-01-01)
(put! "m.vs" "(ns m (:require [k.z :as-alias z]))\n(println :ran)\n")
(check! "an alias alone" "m.vs" 0 ":ran")
(put! "two.vs" "(ns part.one)\n(defn f [] 1)\n(ns two)\n(require '[part.one :as p])\n(println (p/f))\n")
(check! "a namespace the program itself makes" "two.vs" 0 "1")
(put! "both.vs" "(ns both (:require [k.both] [k.sub :as s]))\n(println (s/g))\n")
(put! "k/both.clj" "(ns k.both)\n(ns k.sub)\n(defn g [] 2)\n")
(check! "one of a file's two" "both.vs" 0 "2")
(put! "try.vs" "(ns try)\n(println (try (require 'k.w) true (catch Exception e false)))\n")
(check! "asked for in a try" "try.vs" 0 "false")
(put! "n.clj" (str/replace m "k.c" "k.e"))
(check! "a .clj program" "n.clj" 75 (row "k/e" "k.e" "n.clj"))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
