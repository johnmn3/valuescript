(ns statement-records.driver
  "A program launched again from its records answers for the text it has now: its top-level statements, and the places its
   files are looked for.
   Run: bin/vs run test/hosts/statement-records/driver.vs

   STATEMENTS: a file whose load is statements (a call, a `do` with a def and calls, `#?` taken and not taken, a macro that
   makes two calls) is run, then run after one edit at a time; each answer is written here. No launch may report a unit
   it could not place (RECORDS-UNPLACED): such a unit has no record, and a launch from the records would leave it out.
   RECORDS: each launch must have started from the records, nothing linked. MEASURED before (2026-12-27): every launch linked
   the whole program again.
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

(defn records-of
  "what the cache keeps of the program's file f: the names in its records folders (listed by a process: a program sees its own
   folder only)"
  [f]
  (let [at (str (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")) "/vs/run-records")
        ls (fn [d] (str/split-lines (or (:out (h/proc-run ["ls" "-1" d] {:in :null :out :capture :err :null})) "")))
        p (str/replace (str pwd "/" dir "/" f) "/" "%")]
    (vec (mapcat (fn [k] (if (= k "") [] (ls (str at "/" k "/" p)))) (ls at)))))

(defn launch-of!
  "f run once: its answer, its exit code, no unit unplaced, and the program started from its records (its run list kept,
   program.run) with nothing linked"
  [f args in want code what]
  (let [t0 (System/currentTimeMillis)
        r (h/proc-run (into [(str pwd "/bin/vs") "run" f] args)
                      (cond-> {:cwd (str pwd "/" dir) :in :null :out :capture :err :capture} in (assoc :in :text :in-text in)))
        got (str/trim (:out r))
        lost (filter (fn [l] (or (str/includes? l "RECORDS-UNPLACED") (str/includes? l "linked whole"))) (str/split-lines (:err r)))
        kept (records-of f)
        by-records (and (some #{"program.run"} kept) (not-any? (fn [n] (str/starts-with? n "linked-")) kept))
        ok (and (= code (:exit r)) (= want got) (empty? lost) by-records)]
    (when-not ok (swap! bad inc))
    (println (str (if ok "ok   " "FAIL ") what " · " (quot (- (System/currentTimeMillis) t0) 1000) " s"
                  (if ok "" (str " · exit " (:exit r) " · `" got "`, expected `" want "` " (str/join " " lost)
                                 (if by-records "" " · not started from its records")
                                 (if (= code (:exit r)) "" (:err r))))))
    r))
(defn launch! [what want] (launch-of! "m.vs" [] nil want 0 what))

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
;; a file in the compiler's own mode: a function of fixed arities and a rest argument has its rest arm in a record of its own
(put! "r3/sx/lang.vs" "(ns sx.lang {:vs/lang true})\n(defn jn ([] 0) ([a & more] (if more 2 a)))\n(defn u [] [(jn) (jn 1) (jn 1 2 3)])\n")
(put! "l.vs" "(ns l (:require [sx.lang :as x]))\n(println (pr-str (x/u)))\n")
(launch-of! "l.vs" [] nil "[0 1 2]" 0 "a rest arm in the compiler's own mode")
;; THE FORMS a record run has to put in the linked program's order, and the program's edges: a record type read as a map, a
;; multimethod, two arities, a name declared, called and then defined, a reader conditional in a file that names no
;; dialect, a namespaced symbol (its text holds a NUL), arguments, stdin, and an error nobody catches (exit 1)
(put! "r3/sx/b.cljc" (str "(ns sx.b)\n(def log (atom []))\n(defn note [x] (swap! log conj x))\n(defrecord Pt [x y])\n(def p (->Pt 1 2))\n"
                          "(note (:x p))\n(note (into {} p))\n(defmulti kind :k)\n(defmethod kind :a [m] [:a (:v m)])\n(note (kind {:k :a :v 7}))\n"
                          "(defn hid ([x] (hid x 1)) ([x y] (+ x y)))\n(note (hid 4))\n"
                          "(declare later)\n(note (try (later 1) (catch Exception e :unbound)))\n(defn later [x] [:later x])\n(note (later 1))\n"
                          "#?(:cljs (note :never))\n#?(:clj (note :clj) :default (note :other))\n(note (name 'my.lib/thing))\n"))
(put! "n.vs" (str "(ns n (:require [sx.b :as b]))\n(println (pr-str @b/log))\n(println (pr-str *command-line-args*) (read-line))\n"
                  "(when (seq *command-line-args*) (throw (ex-info \"no one catches this\" {:code 7})))\n"))
(def seen "[1 {:x 1, :y 2} [:a 7] 5 :unbound [:later 1] :clj \"thing\"]")
(launch-of! "n.vs" [] "from stdin\n" (str seen "\nnil from stdin") 0 "forms whose order matters")
(let [r (launch-of! "n.vs" ["a" "b"] "from stdin\n" (str seen "\n(\"a\" \"b\") from stdin") 1 "arguments, stdin, an error nobody catches")]
  (when-not (str/includes? (:err r) "no one catches this") (swap! bad inc) (println (str "FAIL its message is not on stderr: `" (:err r) "`"))))
;; a statement's closure whose text a function of cohost.core has too (the one that pops the bindings), twice in one file.
;; MEASURED before (2026-12-30): no record of it was written and the first run stopped, `RUN-TRIP form 5 clo-349b958877a0a9fb`
(put! "t.vs" "(ns t)\n(def ^:dynamic *x* 1)\n(println (binding [*x* 2] *x*))\n(println (try (binding [*x* 3] *x*) (finally (println *x*))))\n(println (mapv (fn [x] (binding [*x* x] *x*)) [4 5]))\n")
(launch-of! "t.vs" [] nil "2\n1\n3\n[4 5]" 0 "a binding at the top of a file")
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad " launches)"))))
(System/exit (if (= 0 @bad) 0 1))
