(ns private-names.twice
  "KNOWN RED (2026-12-29), 4 of 5, alike with and without the naming fix: a file that holds one top-level text twice.
   It starts vs itself, so its host must run programs. From the root of the tree:
     bin/vs compile test/hosts/private-names/twice.vs -o build/t.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm

   One of the two lines deleted, the next launch still runs both and exits 0: a wrong answer. With a letfn in the line the
   first launch does not start: `linked whole: its records do not hold it`, then `RUN-TRIP form 23222
   cohost.core/nary-inline`, exit 1; the two functions have their records, the two statements none. The records are the
   per-file front's (src/vs/toolchain/records.vs own-records). The names are right: session.vs.
   Not on main 958fa00a9 nor on the release candidate of 2026-12-29, both run: they do not have that front. To fix before it
   is taken. docs/receipts/2026-12-28-private-names/README.md."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir "a full path: under `--dir /::/` a relative one is taken from the root of the disk" (str pwd "/build/private-names-twice-" (System/currentTimeMillis)))
(def bad (atom 0))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(defn check!
  "the program over the libraries ns answers want, and its launch says of no record that it was lost or refused"
  [what ns want]
  (put! "m.vs" (str "(ns m (:require " (str/join " " (map (fn [n] (str "[k." n " :as " n "]")) ns)) "))\n(println "
                    (str/join " " (map (fn [n] (str "(" n "/go 3)")) ns)) ")\n"))
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/m.vs")] {:in :null :out :capture :err :capture})
        got (str/trim (:out r))
        lost (filter (fn [l] (re-find #"(?i)lost|not written|refused|whole again" l)) (str/split-lines (or (:err r) "")))
        ok? (and (= got want) (= 0 (:exit r)) (empty? lost))]
    (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": " got ", not " want " (exit " (:exit r) ") " (if (= got want) (str/join " | " lost) (:err r))))))
    (when-not ok? (swap! bad inc))))

(defn lib [form] (str "(ns k.a)\n(def at (atom [:a]))\n" form "(defn go [n] @at)\n"))
(def one "(swap! at conj (letfn [(q [] (count @at))] (q)))\n")
(def plain "(swap! at conj (count @at))\n")
(put! "k/a.clj" (lib (str one one)))
(check! "twice, the first launch" ["a"] "[:a 1 2]")
(put! "k/a.clj" (lib one))
(check! "once" ["a"] "[:a 1]")
(put! "k/a.clj" (lib (str one one)))
(check! "twice, after a launch with one" ["a"] "[:a 1 2]")
(put! "k/a.clj" (lib (str plain plain)))
(check! "twice, no letfn" ["a"] "[:a 1 2]")
(put! "k/a.clj" (lib plain))
(check! "once, no letfn, the other deleted" ["a"] "[:a 1]")
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
