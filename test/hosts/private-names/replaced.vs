(ns private-names.replaced
  "One file, edited between launches: a function added, then another one replaced. The program must call each function's own
   body. It starts vs itself, so its host must run programs. From the root of the tree:
     bin/vs compile test/hosts/private-names/replaced.vs -o build/t.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm

   RED on main 958fa00a9 (2026-12-29): the third launch of the first sequence answers `:a1 :a1`, not `:a1 :b1`, and exits 0.
   The names of a letfn's functions were memory addresses; a's record, kept from the launch before, and b's, new in this one,
   held the same two. Which edits meet depends on where a launch puts things, so the names are read too: no private name in
   two definitions' records.
   docs/receipts/2026-12-28-private-names/README.md."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir "a full path: under `--dir /::/` a relative one is taken from the root of the disk" (str pwd "/build/private-names-replaced-" (System/currentTimeMillis)))
(def bad (atom 0))
(def kept (str (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")) "/vs/run-records"))
(defn sh "the output of a command: this program itself reads its own folder only" [& a]
  (:out (h/proc-run (vec a) {:in :null :out :capture :err :capture})))
(defn lines [s] (remove str/blank? (str/split-lines (or s ""))))
(defn say! [ok? what more] (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": " more)))) (when-not ok? (swap! bad inc)))

(defn shared
  "the private names that two definitions' records of the program f hold, nil when no record of it was found"
  [f]
  (let [tree (first (lines (sh "find" kept "-mindepth" "2" "-maxdepth" "2" "-name" (str "*" (str/replace f "/" "%")))))
        rows (when tree (lines (sh "grep" "-r" "-a" "-o" "-E" "--include=record" "lfn[0-9a-f-]+" (str tree "/records"))))
        by (reduce (fn [m l] (let [i (str/last-index-of l ":")] (update m (subs l (inc i)) (fnil conj #{}) (subs l 0 i)))) {} rows)]
    (when (seq rows) (vec (keep (fn [[n ds]] (when (< 1 (count ds)) n)) by)))))

(defn launch!
  "one launch of f holding a function per letter, each answering its own keyword"
  [f letters]
  (fs/write-file f (str "(ns m)\n"
                        (str/join "" (map (fn [n] (str "(defn " n " [n] (letfn [(g [x] (if (pos? x) (h (dec x)) :" n "1)) (h [x] (g x))] (g n)))\n")) letters))
                        "(println " (str/join " " (map (fn [n] (str "(" n " 3)")) letters)) ")\n"))
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" f] {:in :null :out :capture :err :capture})
        got (str/trim (:out r)) want (str/join " " (map (fn [n] (str ":" n "1")) letters)) two (shared f) what (str/join " " letters)]
    (say! (and (= got want) (= 0 (:exit r))) (str what " answers") (str got ", not " want " (exit " (:exit r) ") " (when-not (= 0 (:exit r)) (:err r))))
    (say! (= [] two) (str what " names") (if two (str "in two definitions " (str/join " " two)) "no record found"))))

(fs/mkdirs dir)
(doseq [[f steps] [["one.vs" [["k"] ["k" "a"] ["a" "b"]]]
                   ["two.vs" [["k" "m"] ["k" "m" "a"] ["k" "a" "b"]]]]]
  (doseq [s steps] (launch! (str dir "/" f) s)))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
