(ns pack-library.driver
  "A first launch compiles none of VS's own files (docs/architecture.md, THE PACK'S SHELF).
   Run: bin/vs run test/hosts/pack-library/driver.vs

   A program over java.util.Locale, Base64 and StringTokenizer is launched for the first time twice, each time with a cache of
   its own: with the shelf beside the pair, and with the shelf set aside, as if there were none. Both answer the same; the
   first compiled only the program, the second VS's files too; and the program's records are, byte for byte, the same."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def stamp (str "pack-library-" (System/currentTimeMillis)))
(def dir (str pwd "/build/" stamp))
(def shelf (str pwd "/src/vs/kernel/wasm/valuescript-run.library"))
(def bad (atom 0))
(defn check! [what want got] (println (str (if (= want got) "ok   " "FAIL ") what (if (= want got) "" (str ": " (pr-str got) ", not " (pr-str want)))))
  (when-not (= want got) (swap! bad inc)))
(defn sh [& a] (:out (h/proc-run (vec a) {:in :null :out :capture :err :capture})))
(defn env [k] (let [v (System/getenv k)] (when (and v (not= v "")) v)))
(def aot (or (env "VS_AOT_CACHE") (str (or (env "XDG_CACHE_HOME") (str (env "HOME") "/.cache")) "/vs/aot")))
(defn launch! [cache]
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/p.vs")] {:in :null :out :capture :err :capture :env {"XDG_CACHE_HOME" (str dir "/" cache) "VS_AOT_CACHE" aot}})
        t (str/trim (sh "find" (str dir "/" cache "/vs/run-records") "-maxdepth" "2" "-name" "*%p.vs"))]
    {:out [(:exit r) (str/trim (:out r))] :tree t
     :own (count (filter (fn [l] (str/includes? l " vs%")) (str/split-lines (sh "cat" (str t "/harvest.loaded")))))}))

(fs/mkdirs dir)
(fs/write-file (str dir "/p.vs") (str "(ns p (:import (java.util Base64 Locale StringTokenizer)))\n"
                                      "(defn words [s] (let [t (StringTokenizer. s)] (loop [out []] (if (.hasMoreTokens t) (recur (conj out (.nextToken t))) out))))\n"
                                      "(println (words \"a bc d\") (String. (.decode (Base64/getDecoder) \"aGk=\")) (.getLanguage Locale/ENGLISH))\n"))
(def right [0 "[a bc d] hi en"])
(check! "the shelf stands beside the pair" true (fs/file? (str shelf "/key")))
(let [a (launch! "with")]
  (check! "it answers" right (:out a))
  (check! "none of VS's own files was compiled" 0 (:own a))
  (sh "mv" shelf (str shelf ".aside"))
  (let [b (try (launch! "without") (finally (sh "mv" (str shelf ".aside") shelf)))]
    (check! "without the shelf it answers the same" right (:out b))
    (check! "and compiled them itself" true (pos? (:own b)))
    (check! "the records are the same" "" (sh "diff" "-r" (str (:tree a) "/records") (str (:tree b) "/records")))))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
