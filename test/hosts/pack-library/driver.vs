(ns pack-library.driver
  "A first launch compiles none of VS's own files (docs/architecture.md, THE PACK'S SHELF).
   Run: bin/vs run test/hosts/pack-library/driver.vs

   Two programs are launched for the first time twice each, every time with a cache of its own: with the shelf beside the
   pair, and with the shelf set aside, as if there were none. Both answer the same, with the shelf no file it holds is
   compiled, without it they are, and the program's records are, byte for byte, the same. The first program uses files of
   the shelf only (java.util.Locale, Base64, StringTokenizer); the second vs.codec, which is on no shelf and is built on two
   files that are (vs.base.crypto, vs.base.net.bytes): it is compiled beside them."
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
(defn launch! "-> its exit and output, its records' tree, the files of VS's own it compiled" [prog cache]
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/" prog ".vs")] {:in :null :out :capture :err :capture :env {"XDG_CACHE_HOME" (str dir "/" cache) "VS_AOT_CACHE" aot}})
        t (str/trim (sh "find" (str dir "/" cache "/vs/run-records") "-maxdepth" "2" "-name" (str "*%" prog ".vs")))]
    {:out [(:exit r) (str/trim (:out r))] :tree t
     :own (set (keep (fn [l] (let [n (last (str/split l #" "))] (when (str/starts-with? n "vs%") n))) (str/split-lines (sh "cat" (str t "/harvest.loaded")))))}))

(fs/mkdirs dir)
(check! "the shelf stands beside the pair" true (fs/file? (str shelf "/key")))
(def held (set (filter (fn [n] (str/starts-with? n "vs%")) (or (fs/list-names shelf) []))))

(defn both! "prog, its text, what it prints, the files of VS's own that are on no shelf and it needs" [prog text right beside]
  (fs/write-file (str dir "/" prog ".vs") text)
  (let [a (launch! prog (str prog "-with"))]
    (check! (str prog ": it answers") [0 right] (:out a))
    (check! (str prog ": no file of the shelf was compiled") [] (vec (sort (filter held (:own a)))))
    (check! (str prog ": a file that is on no shelf was") beside (vec (sort (filter (set beside) (:own a)))))
    (sh "mv" shelf (str shelf ".aside"))
    (let [b (try (launch! prog (str prog "-without")) (finally (sh "mv" (str shelf ".aside") shelf)))]
      (check! (str prog ": without the shelf it answers the same") [0 right] (:out b))
      (check! (str prog ": and compiled the shelf's files itself") true (boolean (some held (:own b))))
      (check! (str prog ": the records are the same") "" (sh "diff" "-r" (str (:tree a) "/records") (str (:tree b) "/records"))))))

(both! "p" (str "(ns p (:import (java.util Base64 Locale StringTokenizer)))\n"
                "(defn words [s] (let [t (StringTokenizer. s)] (loop [out []] (if (.hasMoreTokens t) (recur (conj out (.nextToken t))) out))))\n"
                "(println (words \"a bc d\") (String. (.decode (Base64/getDecoder) \"aGk=\")) (.getLanguage Locale/ENGLISH))\n")
       "[a bc d] hi en" [])
(both! "q" (str "(ns q (:require [vs.codec :as c]))\n"
                "(defn there [s] (c/base64url-decode (c/base64url-encode s)))\n"
                "(println (c/base64url-encode \"hi?>\") (there \"hi?>\") (c/hex-encode \"hi?>\") (c/url-encode \"a b/c\"))\n")
       "aGk_Pg hi?> 68693f3e a%20b%2Fc" ["vs%src%vs%codec.vs"])
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
