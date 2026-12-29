(ns private-names.letfn
  "A letfn's functions through edits of the letfn, in programs that keep the records of the other files (src/vs/kernel/wasm/
   program_runtime.vs lf_name).
   It starts vs itself, so its host must run programs. From the root of the tree:
     bin/vs compile test/hosts/private-names/letfn.vs -o build/t.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm

   k/a.clj and k/b.clj are one text but for the letter; a's letfn gains a sibling, has its siblings turned round and loses one
   while b's records stay. session.vs beside this file reads the names themselves; one text twice in a file is driver.vs's."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir "a full path: under `--dir /::/` a relative one is taken from the root of the disk" (str pwd "/build/private-names-letfn-" (System/currentTimeMillis)))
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

(defn lib [n fns] (str "(ns k." n ")\n(defn go [n] (letfn [" (str/replace fns ":L" (str ":" n)) "] (g n)))\n"))
(def g "(g [x] (if (pos? x) (h (dec x)) :L1))")
(def h* "(h [x] (g x))")
(put! "k/a.clj" (lib "a" (str g " " h*)))
(put! "k/b.clj" (lib "b" (str g " " h*)))
(check! "both" ["a" "b"] ":a1 :b1")
(put! "k/a.clj" (lib "a" (str "(e [x] [:L2 x]) (g [x] (if (pos? x) (h (dec x)) (e x))) " h*)))
(check! "a sibling more" ["a" "b"] "[:a2 0] :b1")
(put! "k/a.clj" (lib "a" (str h* " " g)))
(check! "the siblings the other way round" ["a" "b"] ":a1 :b1")
(put! "k/a.clj" (lib "a" "(g [x] (if (pos? x) (g (dec x)) :L3))"))
(check! "a sibling less" ["a" "b"] ":a3 :b1")
(put! "k/a.clj" (lib "a" (str g " " h*)))
(check! "as it was" ["a" "b"] ":a1 :b1")
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
