(ns shared-closure-records.driver
  "Two files with one closure, and an edit of a third, of either: every launch answers for the text it has now, from its
   records.
   Run: bin/vs run test/hosts/shared-closure-records/driver.vs

   The closure of a deftype's method has a record named by its content, so the `(count [_] cnt)` of ce.one's type and of
   ce.late's are one record, which says one of the files. ce.mac's macro calls ce.one's function while ce.use compiles. ce.use edited: the harvest installs
   ce.one's records, and the closure must be among them though its record may say ce.late, a later file. ce.late edited so
   that it has no such closure: the record goes with its file and ce.one still names it. MEASURED before (2026-12-27,
   usermanager, ring.util.response edited): `E 24 14 2 … clo-24587ab4ace2f64d`, the harvest refused, the launch over.
   ce.gr: a function with a rest parameter that a macro of its own file calls (instaparse's alt in clout's route macro).
   ce.arm: a function of several arities with a rest arm, two records, that a macro of its own file calls; another function of
   the file edited, the file is compiled with both of them installed. MEASURED before (2026-12-27, clout): the arm was not.
   It is a program and not a deftest because `vs test` runs a test with no host that starts processes."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
;; relative on purpose: `vs run` gives a program the working directory as its root
(def dir (str "build/shared-closure-records-" (System/currentTimeMillis)))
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
        by-records (and (some #{"program.run"} kept) (not-any? #{"harvest.refused"} kept) (not-any? (fn [n] (str/starts-with? n "linked-")) kept))
        ok (and (= code (:exit r)) (= want got) (empty? lost) by-records)]
    (when-not ok (swap! bad inc))
    (println (str (if ok "ok   " "FAIL ") what " · " (quot (- (System/currentTimeMillis) t0) 1000) " s"
                  (if ok "" (str " · exit " (:exit r) " · `" got "`, expected `" want "` " (str/join " " lost)
                                 (if by-records "" " · not started from its records")
                                 (if (= code (:exit r)) "" (:err r))))))
    r))
(defn launch! [what want] (launch-of! "m.vs" [] nil want 0 what))

(put! "deps.edn" "{:paths [\"r\"]}")
(put! "m.vs" "(ns m (:require [ce.one :as o] [ce.mac] [ce.use :as u] [ce.gr] [ce.late :as l]))\n(println (u/ks) (o/pick [1 2 3]) (l/late 9) l/kd)\n")
(put! "r/ce/one.clj" "(ns ce.one)\n(deftype Box [cnt] clojure.lang.Counted (count [_] cnt))\n(defn pick [xs] [(count (->Box (count xs)))])\n")
(put! "r/ce/mac.clj" "(ns ce.mac (:require [ce.one :as one]))\n(defmacro keys-of [xs] (one/pick xs))\n")
(put! "r/ce/gr.clj" (str "(ns ce.gr)\n(defn alt [& ps] (cond (every? #(= % :eps) ps) :eps (= 1 (count ps)) (first ps) :else {:tag :alt :ps ps}))\n"
                         "(defn kind [p] (case (:tag p) :alt :is-alt :str :is-str))\n(defmacro k [] (kind (alt {:tag :str} {:tag :str})))\n"))
(defn use! [end] (put! "r/ce/use.clj" (str "(ns ce.use (:require [ce.mac :as mac]))\n(defn ks [] (conj (mac/keys-of [1 2]) " end "))\n")))
(defn late! [body] (put! "r/ce/late.clj" (str "(ns ce.late (:require [ce.gr :as gr]))\n(deftype Crate [cnt] clojure.lang.Counted (count [_] " body "))\n(defn late [n] (count (->Crate n)))\n(def kd (gr/k))\n")))
(use! ":first") (late! "cnt")
(launch! "first run" "[2 :first] [3] 9 :is-alt")
(use! ":edited")
(launch! "the file whose macro calls the closure's function" "[2 :edited] [3] 9 :is-alt")
(late! "(* 2 cnt)")
(launch! "the later file, its closure now another" "[2 :edited] [3] 18 :is-alt")
(launch! "again" "[2 :edited] [3] 18 :is-alt")
(use! ":twice")
(launch! "the first edit once more, the closure's record the earlier file's" "[2 :twice] [3] 18 :is-alt")
;; ce.late has ce.one's closure again: ce.one stands and is no part of this harvest. MEASURED before (2026-12-28, two sessions of
;; usermanager's files): `RECORDS-REFUSED clo-… its home … is not mapped in this write`
(late! "cnt")
(launch! "the later file, its closure again the earlier one's" "[2 :twice] [3] 9 :is-alt")
(launch! "again" "[2 :twice] [3] 9 :is-alt")
(put! "r/ce/one.clj" "(ns ce.one)\n(deftype Box [cnt] clojure.lang.Counted (count [_] (inc cnt)))\n(defn pick [xs] [(count (->Box (count xs)))])\n")
(launch! "the file of the function" "[3 :twice] [4] 9 :is-alt")
(put! "n.vs" "(ns n (:require [ce.arm :as a]))\n(println (a/g) (a/f) (a/f 4 5))\n")
(defn arm! [end] (put! "r/ce/arm.clj" (str "(ns ce.arm)\n(defn f ([] :none) ([a & r] [a r]))\n(defmacro mm [] (pr-str (f 1 2 3)))\n(def at-load (f 6 7))\n"
                                           "(defn g [] [(mm) at-load " end "])\n")))
(arm! ":first")
(launch-of! "n.vs" [] nil "[[1 (2 3)] [6 (7)] :first] :none [4 (5)]" 0 "a function of two arities, first run")
(arm! ":edited")
(launch-of! "n.vs" [] nil "[[1 (2 3)] [6 (7)] :edited] :none [4 (5)]" 0 "its file edited beside it")
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad " launches)"))))
(System/exit (if (= 0 @bad) 0 1))
