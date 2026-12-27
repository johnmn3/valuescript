(ns statement-records.driver
  "A program launched again from its records answers for the text it has now: its top-level statements, and the places its
   files are looked for.
   Run: bin/vs run test/hosts/statement-records/driver.vs

   STATEMENTS: a file whose load is statements (a call, a `do` with a def and calls, `#?` taken and not taken, a macro that
   makes two calls) is run, then run after one edit at a time; each answer is written here. No launch may report a unit
   it could not place (RECORDS-UNPLACED): such a unit has no record, and a launch from the records would leave it out.
   PLACES: the library's file is kept, and another file of its name is written in an earlier root, then deps.edn names
   another folder. MEASURED before (2026-12-27): both launches answered the old library's text from the kept launch.
   It is a program and not a deftest because `vs test` runs a test with no host that starts processes."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
;; relative on purpose: `vs run` gives a program the working directory as its root
(def dir (str "build/statement-records-" (System/currentTimeMillis)))
(def bad (atom 0))

(defn put! [f text]
  (let [p (str dir "/" f)]
    (when-not (and (fs/mkdirs (subs p 0 (str/last-index-of p "/"))) (fs/write-file p text))
      (throw (ex-info (str "not written: " p) {})))))

(defn launch! [what want]
  (let [t0 (System/currentTimeMillis)
        r (h/proc-run [(str pwd "/bin/vs") "run" "m.vs"] {:cwd (str pwd "/" dir) :in :null :out :capture :err :capture})
        got (str/trim (:out r))
        lost (filter (fn [l] (str/includes? l "RECORDS-UNPLACED")) (str/split-lines (:err r)))
        ok (and (= 0 (:exit r)) (= want got) (empty? lost))]
    (when-not ok (swap! bad inc))
    (println (str (if ok "ok   " "FAIL ") what " · " (quot (- (System/currentTimeMillis) t0) 1000) " s"
                  (if ok "" (str " · exit " (:exit r) " · `" got "`, expected `" want "` " (str/join " " lost)
                                 (if (= 0 (:exit r)) "" (:err r))))))))

(def head "(ns sx.a)\n(def log (atom []))\n(defn note \"adds\" [x] (swap! log conj x))\n")
(defn lib [one do-form more tail]
  (str "#vs/dialect \"clj\"\n" head one "\n" do-form "\n#?(:cljs (note :never))\n#?(:clj (note :clj))\n"
       "(defmacro both [a b] `(do (note ~a) (note ~b)))\n" more "(both 5 6)\n" tail "\n"))
(def do1 "(do (defn twice [x] (* 2 x)) (note (twice 1)) (note (twice 2)))")

(put! "deps.edn" "{:paths [\"r1\" \"r2\"]}")
(put! "m.vs" "(ns m (:require [sx.a :as a]))\n(println (pr-str @a/log))\n")
(put! "r2/sx/a.vs" (lib "(note :one)" do1 "" "(note :last)"))
(launch! "first run" "[:one 2 4 :clj 5 6 :last]")
(launch! "again" "[:one 2 4 :clj 5 6 :last]")
(put! "r2/sx/a.vs" (lib "(note :uno)" do1 "" "(note :last)"))
(launch! "a statement edited" "[:uno 2 4 :clj 5 6 :last]")
(put! "r2/sx/a.vs" (lib "(note :uno)" "(do (defn twice [x] (* 3 x)) (note (twice 1)) (note (twice 2)))" "" "(note :last)"))
(launch! "a do edited" "[:uno 3 6 :clj 5 6 :last]")
(put! "r2/sx/a.vs" (lib "(note :uno)" do1 "(note :new)\n" "(note :last)"))
(launch! "a statement put between" "[:uno 2 4 :clj :new 5 6 :last]")
(put! "r2/sx/a.vs" (lib "(note :uno)" do1 "" "(note :last) (note :end)"))
(launch! "one taken out, one added at the end" "[:uno 2 4 :clj 5 6 :last :end]")
(put! "r1/sx/a.vs" "(ns sx.a)\n(def log (atom [:earlier-root]))\n")
(launch! "a file of the name in an earlier root" "[:earlier-root]")
(put! "r3/sx/a.vs" "(ns sx.a)\n(def log (atom [:other-paths]))\n")
(put! "deps.edn" "{:paths [\"r3\"]}")
(launch! "deps.edn names another folder" "[:other-paths]")
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad " launches)"))))
(System/exit (if (= 0 @bad) 0 1))
