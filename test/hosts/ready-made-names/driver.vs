(ns ready-made-names.driver
  "A file may take the names of a namespace VS ships compiled: `:use`, `:refer :all` (src/vs/main/run.vs served-names-given).
   Run: bin/vs run test/hosts/ready-made-names/driver.vs

   MEASURED before (2027-01-01): each of these programs ended `Unable to resolve symbol: as-file in this context` (shell:
   `copy`). Each runs as it is and again with one line edited; the JVM prints the lines below. `kind` and `file-of` are
   private names of VS's own clojure.java.io, which no program takes. `sh` itself calls Runtime.exec, which VS has not: here
   the namespace is compiled and loaded, no more."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir (str "build/ready-made-names-" (System/currentTimeMillis)))
(defn put! [f t] (fs/mkdirs (fs/dirname f)) (when-not (fs/write-file f t) (throw (ex-info (str "not written: " f) {}))))

(def bad (atom 0))
(doseq [[n text want] [["only" "(ns only (:use [clojure.java.io :only (as-file copy)]))\n(println 1 (str (as-file \"x\")))\n" "x"]
                       ["all" "(ns all (:require [clojure.java.io :refer :all]))\n(defn kind [x] [:mine x])\n(defn file-of [x] x)\n(println 1 (str (as-file \"x\")) (kind 2) (file-of 3))\n" "x [:mine 2] 3"]
                       ["shell" "(ns shell (:require [clojure.java.shell :as sh]))\n(println 1 (sh/with-sh-dir \"x\" sh/*sh-dir*))\n" "x"]]
        k [1 2]]
  (put! (str dir "/" n ".vs") (str/replace text "println 1" (str "println " k)))
  (let [r (h/proc-wait (h/proc-spawn [(str pwd "/bin/vs") "run" (str dir "/" n ".vs")] {:in :null :out :capture :err :capture}))
        ok? (and (= 0 (:exit r)) (= (str k " " want) (str/trim (:out r))))]
    (when-not ok? (swap! bad inc))
    (println (str (if ok? "ok   " "FAIL ") n (if (= k 1) " first" " edited") (if ok? "" (str ": exit " (:exit r) " " (:out r) (:err r)))))))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
