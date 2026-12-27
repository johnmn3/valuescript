(ns private-names.driver
  "A function the compiler names itself keeps to its own file, whichever sessions compiled the two (src/vs/kernel/wasm/
   program_runtime.vs lf_name, hb_lift; boot.vs ses_unit).
   Run: bin/vs run test/hosts/private-names/driver.vs

   k/a.clj and k/b.clj are one text but for the letter: a letfn, and a defn in a branch, whose functions the compiler names.
   The program requires a and runs, then b in its place and runs, then both. The two files were compiled by two sessions that
   were alike up to there, so what tells two names of one session apart (where a form's nodes lie) is the same in both.

   MEASURED before (2026-12-27): `both` answered :a1 :a2 :a1 :b2, b's letfn run with a's functions.
   A file compiled again names them as before: the names said where the nodes lay, so a function put in above them made the
   writer miss the old names (RECORDS-LOST) and refuse the file."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir (str "build/private-names-" (System/currentTimeMillis)))
(def bad (atom 0))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(defn lib [n]
  (str "(ns k." n ")\n(defn f [n] (letfn [(g [x] (if (pos? x) (h (dec x)) :" n "1)) (h [x] (g x))] (g n)))\n"
       "(defn b [n] (if (pos? n) (do (defn inner [] :" n "2) (inner)) :no))\n"))
(defn check! [what ns want]
  (put! "m.vs" (str "(ns m (:require " (str/join " " (map (fn [n] (str "[k." n " :as " n "]")) ns)) "))\n(println "
                    (str/join " " (map (fn [n] (str "(" n "/f 3) (" n "/b 1)")) ns)) ")\n"))
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/m.vs")] {:in :null :out :capture :err :capture}) got (str/trim (:out r))]
    (println (str (if (= got want) "ok   " "FAIL ") what (if (= got want) "" (str ": " got ", not " want " (exit " (:exit r) ") " (:err r)))))
    (when-not (= got want) (swap! bad inc))))

(put! "k/a.clj" (lib "a"))
(put! "k/b.clj" (lib "b"))
(check! "a" ["a"] ":a1 :a2")
(check! "b in its place" ["b"] ":b1 :b2")
(check! "both" ["a" "b"] ":a1 :a2 :b1 :b2")
(put! "k/a.clj" (str/replace (lib "a") "(defn f " "(defn z [x] (str x 1))\n(defn f "))
(check! "a function above" ["a" "b"] ":a1 :a2 :b1 :b2")
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
