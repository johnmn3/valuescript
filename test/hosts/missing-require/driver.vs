(ns missing-require.driver
  "A program that requires a namespace nothing serves is refused with the namespace's name and the file that requires it,
   in its first launch, after an edit, and when a library of its own requires it; what is served, or asked for in a try, runs.
   Run: bin/vs run test/hosts/missing-require/driver.vs

   MEASURED before (2027-01-01): `vs run` started the program, which ended `Attempting to call unbound fn: #'no.such.lib/f`."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir (str "build/missing-require-" (System/currentTimeMillis)))
(defn put! [f t] (let [f (str dir "/" f)] (fs/mkdirs (fs/dirname f)) (when-not (fs/write-file f t) (throw (ex-info (str "not written: " f) {})))))
(defn run [f]
  (h/proc-wait (h/proc-spawn ["env" (str pwd "/bin/vs") "run" (str dir "/" f)] {:in :null :out :capture :err :capture})))

(def bad (atom 0))
(defn check [what ok? r]
  (when-not ok? (swap! bad inc))
  (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": exit " (:exit r) " " (:out r) (:err r))))))
(defn refused [what f lib by]
  (let [r (run f) t (str (:out r) (:err r))]
    (check what (and (not= 0 (:exit r)) (str/includes? t (str "no source for namespace " lib " (required by " by ")"))) r)))
(defn answers [what f out] (let [r (run f)] (check what (and (= 0 (:exit r)) (= out (str/trim (:out r)))) r)))

(put! "first.vs" "(ns first (:require [no.such.lib :as x]))\n(println \"ran\" (x/f 1))\n")
(refused "a first launch" "first.vs" "no.such.lib" "first.vs")

(put! "edited.vs" "(ns edited (:require [clojure.string :as str]))\n(println (str/upper-case \"ran\"))\n")
(answers "before the edit" "edited.vs" "RAN")
(put! "edited.vs" "(ns edited (:require [clojure.string :as str] [no.such.other :as o]))\n(println (str/upper-case \"ran\") (o/f))\n")
(refused "after an edit" "edited.vs" "no.such.other" "edited.vs")
(put! "edited.vs" "(ns edited (:require [clojure.string :as str]))\n(println (str/upper-case \"again\"))\n")
(answers "the edit taken back" "edited.vs" "AGAIN")

(put! "part/lib.vs" "(ns part.lib (:require [no.such.deep :as d]))\n(defn twice [x] (* 2 x))\n")
(put! "through.vs" "(ns through (:require [part.lib :as l]))\n(println (l/twice 2))\n")
(refused "through a library" "through.vs" "no.such.deep" "lib.vs")

(put! "guarded.vs" "(ns guarded (:require [clojure.set :as set]))\n(def there (try (require 'no.such.optional) true (catch Exception e false)))\n(println there (set/union #{1} #{}))\n")
(answers "asked for in a try" "guarded.vs" "false #{1}")

(put! "prefix.vs" "(ns prefix (:require [clojure [string] [set]]))\n(println (clojure.string/upper-case \"ran\") (clojure.set/union #{1} #{}))\n")
(answers "a prefix list" "prefix.vs" "RAN #{1}")
(put! "named.vs" "(ns named (:require [no.such.spec :as-alias n]))\n(println \"ran\")\n")
(answers "an alias of a namespace with no source" "named.vs" "ran")

(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
