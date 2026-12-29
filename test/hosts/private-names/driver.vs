(ns private-names.driver
  "A function the compiler names itself keeps to its own file, whichever sessions compiled the two (src/vs/kernel/wasm/
   program_runtime.vs lf_name, hb_lift; boot.vs ses_unit).
   It starts vs itself, so its host must run programs. From the root of the tree:
     bin/vs compile test/hosts/private-names/driver.vs -o build/t.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm

   k/a.clj and k/b.clj are one text but for the letter: a letfn, and a defn in a branch, whose functions the compiler names.
   The program requires a and runs, then b in its place and runs, then both. The two files were compiled by two sessions that
   were alike up to there, so what tells two names of one session apart (where a form's nodes lie) is the same in both.

   MEASURED before (2026-12-27): `both` answered :a1 :a2 :a1 :b2, b's letfn run with a's functions.
   A file compiled again names them as before: the names said where the nodes lay, so a function put in above them made the
   writer miss the old names (RECORDS-LOST) and refuse the file. A closure's name (clo-…) still counts the session's named
   functions when it holds one; no case here reads those."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir "a full path: under `--dir /::/` a relative one is taken from the root of the disk" (str pwd "/build/private-names-" (System/currentTimeMillis)))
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
;; three files, each compiled by a session of its own; then one of them again while the records of the other two stay
(put! "k/a.clj" (lib "a"))
(put! "k/c.clj" (lib "c"))
(check! "c alone" ["c"] ":c1 :c2")
(check! "three files" ["a" "b" "c"] ":a1 :a2 :b1 :b2 :c1 :c2")
(check! "three files, the other way round" ["c" "b" "a"] ":c1 :c2 :b1 :b2 :a1 :a2")
(put! "k/b.clj" (str/replace (lib "b") ":b1" ":b9"))
(check! "one of three edited in its letfn" ["a" "b" "c"] ":a1 :a2 :b9 :b2 :c1 :c2")
(put! "k/b.clj" (str/replace (lib "b") ":b2" ":b8"))
(check! "and in its branch" ["a" "b" "c"] ":a1 :a2 :b1 :b8 :c1 :c2")
;; a function that names itself inside each of the two, below an edit: its own slot is in the content its holder is named by
(defn deep [n] (str "(ns k." n ")\n(defn f [n] (letfn [(g [x] ((fn me [y] (if (pos? y) (me (dec y)) :" n "1)) x)) (h [x] (g x))] (h n)))\n"
                    "(defn b [n] (if (pos? n) (do (defn inner [] ((fn me [y] (if (pos? y) (me (dec y)) :" n "2)) 2)) (inner)) :no))\n"))
(put! "k/a.clj" (deep "a"))
(put! "k/b.clj" (deep "b"))
(check! "self-naming fns within" ["a" "b" "c"] ":a1 :a2 :b1 :b2 :c1 :c2")
(put! "k/a.clj" (str/replace (deep "a") "(defn f " "(defn z [g] (fn zz [x] (g (g x))))\n(defn f "))
(check! "one more above them" ["a" "b" "c"] ":a1 :a2 :b1 :b2 :c1 :c2")
;; the names themselves, as the records of m.vs keep them: 0x01 "lfn…" and 0x01 "hb…"
(def kept (str (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")) "/vs/run-records"))
(defn sh "the output of a command: this program itself reads its own folder only" [& a] (:out (h/proc-run (vec a) {:in :null :out :capture :err :capture})))
(defn trees [] (remove str/blank? (str/split-lines (or (sh "find" kept "-mindepth" "2" "-maxdepth" "2" "-name" (str "*" (str/replace (str dir "/m.vs") "/" "%"))) ""))))
(defn names []
  (set (for [t (trees) p (str/split-lines (or (sh "find" (str t "/records") "-mindepth" "2" "-maxdepth" "2") ""))
             :let [n (subs p (min (count p) (count (str t "/records/"))))]
             :when (or (str/starts-with? n "_/%01lfn") (str/starts-with? n "%01hb"))]
         n)))
;; the program's records gone: what stands after the next run was written by it
(defn forget! [] (doseq [t (trees)] (sh "rm" "-rf" t)))
(defn same! [what a b]
  (let [ok? (and (seq a) (every? b a))]
    (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": " (pr-str a) ", then " (pr-str b)))))
    (when-not ok? (swap! bad inc))))
(put! "k/a.clj" (lib "a"))
(forget!)
(check! "a again" ["a"] ":a1 :a2")
(let [before (names)]
  (forget!)
  (put! "k/a.clj" (str/replace (lib "a") "(defn f " "(defn z [x] (let [y (str x 1)] (if (= y \"\") [x y] {:x x :y y})))\n(defn f "))
  (check! "a function above, alone" ["a"] ":a1 :a2")
  (same! "it changes no name below it" before (names)))
;; one text twice, whose macro means something else the second time: two functions, two names
(put! "k/a.clj" (str "(ns k.a)\n(def at (atom []))\n(defmacro m [] 1)\n(swap! at conj (letfn [(g [] (m))] (g)))\n(defmacro m [] 2)\n"
                     "(swap! at conj (letfn [(g [] (m))] (g)))\n(defn f [_] @at)\n(defn b [_] :a2)\n"))
(check! "one text twice" ["a"] "[1 2] :a2")
;; and the second of the two compiled again alone
(put! "k/a.clj" (str/replace (fs/read-text (str dir "/k/a.clj")) "[] 2)" "[] 3)"))
(check! "one text twice, the second's macro edited" ["a"] "[1 3] :a2")
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
