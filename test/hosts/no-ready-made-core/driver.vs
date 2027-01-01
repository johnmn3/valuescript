(ns no-ready-made-core.driver
  "A program on an install whose ready-made core is absent or another pair's: it is linked whole (src/vs/main/run.vs link!).
   Run: bin/vs run test/hosts/no-ready-made-core/driver.vs (the link's native build is the whole core's: minutes, once)

   MEASURED before (2027-01-01): the program below ended `RUN-TRIP form 23228 cohost.core/nary-inline`, exit 1, in its first
   launch and in every later one: the harvest's dump was linked, which held only what the program reaches of the served stream."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir (str "build/no-ready-made-core-" (System/currentTimeMillis)))
(defn put! [f t] (fs/mkdirs (fs/dirname f)) (when-not (fs/write-file f t) (throw (ex-info (str "not written: " f) {}))))

(put! (str dir "/part/lib.vs") "(ns part.lib)\n(defn twice [x] (let [f (fn [y] (* y x))] (f 2)))\n")
(put! (str dir "/main.vs") "(ns main (:require [part.lib :as l] [clojure.string :as str]))\n(println \"two\" (l/twice 7) (str/join \"-\" (map inc [1 2 3])))\n")
(def bad (atom 0))
(doseq [k ["first" "again"]]
  (let [r (h/proc-wait (h/proc-spawn ["env" (str "VS_RUN_CORE=" pwd "/" dir "/no-core.wasm") (str pwd "/bin/vs") "run" (str dir "/main.vs")]
                                     {:in :null :out :capture :err :capture}))
        ok? (and (= 0 (:exit r)) (= "two 14 2-3-4" (str/trim (:out r))))]
    (when-not ok? (swap! bad inc))
    (println (str (if ok? "ok   " "FAIL ") k (if ok? "" (str ": exit " (:exit r) " " (:out r) (:err r)))))))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
