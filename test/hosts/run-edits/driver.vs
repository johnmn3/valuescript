(ns run-edits.driver
  "`vs run` after an edit answers what the file says now (src/vs/main/plan.vs callers).
   Run: bin/vs run test/hosts/run-edits/driver.vs

   `vs run` keeps a file's compiled definitions and compiles only what an edit changed. A loop or a reduce can hold a copy of
   its step function's body, and the caller's record says nothing of it. MEASURED before (2026-12-30): `step` edited from 0.5
   to 2.0 to 4.0, the file printed 5.0 all three times, exit 0. A definition that names an edited one is now compiled with
   it, itself or through others; one that does not keeps its record (the last checks)."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def vs "the command under test: VS_UNDER_TEST, words separated by blanks, or this tree's own"
  (if-let [v (System/getenv "VS_UNDER_TEST")] (str/split v #" ") [(str pwd "/bin/vs")]))
(def dir "relative on purpose: `vs run` gives a program the working directory as its root" (str "build/run-edits-" (System/currentTimeMillis)))
(def kept (str (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")) "/vs/run-records"))
(def bad (atom 0))
(defn check! [what want got]
  (println (str (if (= got want) "ok   " "FAIL ") what (if (= got want) "" (str ": " (pr-str got) ", not " (pr-str want)))))
  (when-not (= got want) (swap! bad inc)))
(defn sh [argv] (h/proc-run argv {:in :null :out :capture :err :capture}))
(defn run! "the last line the program prints, the file's text t written first" [f t]
  (fs/mkdirs dir)
  (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {})))
  (last (str/split-lines (str/trim (:out (sh (into vs ["run" (str dir "/" f)])))))))
(defn records "the folder of file f's kept definitions" [f]
  (str/trim (:out (sh ["find" kept "-path" (str "*" (str/replace (str pwd "/" dir "/" f) "/" "%") "/records") "-prune"]))))

(def loops "(defn run [k] (loop [i 0 s {:x 0.0 :n 0}] (if (< i k) (recur (inc i) (step s)) s)))\n")
(def shapes
  "[what, the file's text with @ where the edited number stands]"
  [["loop" (str "(defn step [s] (assoc s :x (+ (get s :x) @) :n (+ (get s :n) 1)))\n" loops)]
   ["reduce" "(defn step [s _] (assoc s :x (+ (get s :x) @) :n (+ (get s :n) 1)))\n(defn run [k] (reduce step {:x 0.0 :n 0} (range k)))\n"]
   ["through" (str "(defn add [x] (+ x @))\n(defn step [s] (assoc s :x (add (get s :x)) :n (+ (get s :n) 1)))\n" loops)]
   ["macro" "(defn step [s] (assoc s :x (+ (get s :x) @) :n (+ (get s :n) 1)))\n(defmacro one [s] (list 'step s))\n(defn run [k] (loop [i 0 s {:x 0.0 :n 0}] (if (< i k) (recur (inc i) (one s)) s)))\n"]
   ["quoted" "(defn step' [s] (assoc s :x (+ (get s :x) @) :n (+ (get s :n) 1)))\n(defn run [k] (loop [i 0 s {:x 0.0 :n 0}] (if (< i k) (recur (inc i) (step' s)) s)))\n"]])
(defn text [nm body v] (str "(ns " nm ")\n(defn other [x] (* 3 x))\n" (str/replace body "@" v) "(println (:x (run 10)) (other 2))\n"))

(doseq [[nm body] shapes [v want] [["0.5" "5.0 6"] ["2.0" "20.0 6"] ["4.0" "40.0 6"] ["4.0" "40.0 6"] ["0.5" "5.0 6"]]]
  (check! (str nm ", the step adds " v) want (run! (str nm ".vs") (text nm body v))))

;; an edit that changes what a name means: a record's fields in another order; a core name the file now has itself
(doseq [[what f t want]
        [["a record" "fields.vs" "(ns fields)\n(defrecord R [p q])\n(defn named [] (:p (map->R {:p 1 :q 2})))\n(defn placed [] (:p (->R 10 20)))\n(println (named) (placed))\n" "1 10"]
         ["its fields the other way round" "fields.vs" "(ns fields)\n(defrecord R [q p])\n(defn named [] (:p (map->R {:p 1 :q 2})))\n(defn placed [] (:p (->R 10 20)))\n(println (named) (placed))\n" "1 20"]
         ["core's second" "own.vs" "(ns own)\n(defn use-it [] (second [1 2 3]))\n(println (use-it))\n" "2"]
         ["the file's own second" "own.vs" "(ns own (:refer-clojure :exclude [second]))\n(defn second [x] 42)\n(defn use-it [] (second [1 2 3]))\n(println (use-it))\n" "42"]]]
  (check! what want (run! f t)))

;; a run ended while it wrote: the new callee's record lies beside the caller's old one, and the file `writing` names both
(let [body (second (first shapes)) f "cut.vs" at (fn [n] (str (records f) "/cut/" n))]
  (check! "a new file" "5.0 6" (run! f (text "cut" body "0.5")))
  (sh ["cp" "-rp" (at "run") (str dir "/run-before")])
  (check! "edited" "20.0 6" (run! f (text "cut" body "2.0")))
  (sh ["rm" "-rf" (at "run")])   ;; the records lie outside the program's root: a process reaches them
  (sh ["cp" "-rp" (str dir "/run-before") (at "run")])
  (sh ["sh" "-c" "printf 'cut/step\\ncut/run' > \"$1/writing\"; rm -f \"$1/plan\"" "sh" (fs/dirname (records f))])   ;; a write takes the plan away before it begins (plan/aside!)
  (check! "after a run that was ended while it wrote" "20.0 6" (run! f (text "cut" body "2.0")))
  (check! "and the mark is gone" "" (:out (sh ["find" (fs/dirname (records f)) "-maxdepth" "1" "-name" "writing"]))))

;; an edit that does not compile says where, in the file's own lines, before the program is compiled whole; and what it was is run again.
;; MEASURED before (2026-12-31, usermanager with a defn without parameters): 115 s, and no file, line or reason
(let [f "broken.vs" at (fn [x] (str "(ns broken)\n(defn other [x] (* 3 x))\n\n(defn asked \"all\"\n" x "\n(println (asked 1) (other 2))\n"))
      said (fn [t] (fs/write-file (str dir "/" f) t)
                   (let [r (sh (into vs ["run" (str dir "/" f)])) e (:err r) end (subs e (or (str/last-index-of e "Syntax error") 0))]
                                 {:again (boolean (re-find #"[(][^()]*broken[.]vs:[0-9]+:[0-9]+[)]" end)) :exit (:exit r) :place (second (re-find #"\(([^()]*broken[.]vs:[0-9]+:[0-9]+)\)" e)) :early (str/includes? e "\nvs: compiling the whole program to be sure\n")
                                  :why (boolean (some (fn [w] (str/includes? e w)) ["parameter vector" "Unable to resolve symbol: nowhere in this context"]))}))]
  (check! "a file that compiles" "2 6" (run! f (at "  [x]\n  (+ x 1))")))
  (check! "a defn without parameters" {:again true :exit 1 :place (str dir "/" f ":4:1") :early true :why true} (said (at "  \"twice\"\n  (+ 1 1))")))
  (check! "an unknown name" {:again true :exit 1 :place (str dir "/" f ":6:3") :early true :why true} (said (at "  [x]\n  (nowhere x))")))
  (check! "and as it was" "2 6" (run! f (at "  [x]\n  (+ x 1))"))))

;; a `(declare …)` over definitions the edit leaves as they are: each name's definition and its declaration have records of their own.
;; MEASURED before (2026-12-31): `RECORDS-LOST declared.vs declared/e`, nothing written, the program compiled whole at every edit
(let [f "declared.vs" at (fn [n] (str "(ns declared)\n(declare b d e g)\n(defn a [x] (if (pos? x) (b (dec x)) x))\n(defn b [x] (a x))\n(defn c [] " n ")\n(defn d [] (e 1))\n(defn e [x] (g x))\n(defn g [x] (+ x 1))\n(println (a 3) (c) (d))\n"))
      said (fn [n] (fs/write-file (str dir "/" f) (at n))
             (let [r (sh (into vs ["run" (str dir "/" f)]))]
               [(last (str/split-lines (str/trim (:out r)))) (str/includes? (:err r) "RECORDS-") (:out (sh ["find" (fs/dirname (records f)) "-maxdepth" "1" "-name" "harvest.refused"]))]))]
  (check! "a declare over later definitions" "0 1 2" (run! f (at 1)))
  (check! "another function edited" ["0 2 2" false ""] (said 2))
  (check! "and again" ["0 3 2" false ""] (said 3)))

;; what an edit does not reach keeps its record
(let [f "loop.vs" body (second (first shapes))
      stamp (fn [n] (:out (sh ["stat" "-c" "%i %y" (str (records f) "/loop/" n "/record")])))
      before (mapv stamp ["other" "step" "run"])]
  (check! "three records" [true true true] (mapv (fn [s] (not= "" (str/trim s))) before))
  (check! "one more edit" "30.0 6" (run! f (text "loop" body "3.0")))
  (check! "written again: other, step, run" [false true true] (mapv (fn [a b] (not= a b)) before (mapv stamp ["other" "step" "run"]))))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
