(ns killed-launch.driver
  "A launch that ends in the middle leaves the program's records as good as it found them (src/vs/main/run.vs inc-harvest!,
   src/vs/main/plan.vs aside!): the old ones stand until the new ones do, and the next launch compiles what was open, no more.
   Run: bin/vs run test/hosts/killed-launch/driver.vs

   A program p over a library of its own, lib/shop/{price,tax,cart}.vs. After its first launch one body of tax.vs is edited, and
   the launch is killed 1, 2, 3 … seconds after its start, until one is quick enough to end: after each kill every definition
   still has a record. The launch after them gives the new answer and compiled no file but the edited one and its caller's; a
   macro is then edited and killed over the same way, since a new macro empties a file's records before the file is compiled."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def stamp (str "killed-launch-" (System/currentTimeMillis)))
(def dir (str "build/" stamp))
(def bad (atom 0))
(defn check! [what want got] (println (str (if (= want got) "ok   " "FAIL ") what (if (= want got) "" (str ": " (pr-str got) ", not " (pr-str want)))))
  (when-not (= want got) (swap! bad inc)))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(defn sh [& a] (:out (h/proc-run (vec a) {:in :null :out :capture :err :capture})))
(def cache (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")))
(defn tree [] (str/trim (sh "find" (str cache "/vs/run-records") "-maxdepth" "2" "-name" (str "*" stamp "%p.vs"))))
(defn records "the definitions that have a record; the cache is outside what a program may open, so `find` reads it" []
  (set (remove str/blank? (str/split-lines (sh "find" (str (tree) "/records") "-name" "record" "-printf" "%P\n")))))
(defn loaded [] (set (map (fn [l] (last (str/split l #"%"))) (remove str/blank? (str/split-lines (sh "cat" (str (tree) "/harvest.loaded")))))))
(defn launch! [secs]
  (let [r (h/proc-run ["timeout" "-s" "KILL" (str secs) (str pwd "/bin/vs") "run" (str dir "/p.vs")]
                      {:in :null :out :capture :err :capture :env {"VS_LIB_ROOTS" (str pwd "/" dir "/lib")}})]
    [(= 0 (:exit r)) (str/trim (:out r))]))

(def price "(ns shop.price)\n(defmacro cents [x] (list '* 100 x))\n(defn of [x] (get {:tea 3 :cup 5} x))\n(def shelf [:tea :cup])\n")
(def tax "(ns shop.tax)\n(defn on [x] (quot x 10))\n(defn label [] \"tax\")\n")
(def cart "(ns shop.cart (:require [shop.price :as p] [shop.tax :as t]))\n(defn total [] (let [s (p/cents (reduce + (map p/of p/shelf)))] [(t/label) (+ s (t/on s))]))\n")

(put! "lib/shop/price.vs" price) (put! "lib/shop/tax.vs" tax) (put! "lib/shop/cart.vs" cart)
(put! "p.vs" "(ns p (:require [shop.cart :as c]))\n(println (c/total))\n")
(check! "first launch" [true "[tax 880]"] (launch! 600))

(defn killed-over!
  "launches of the edited program killed one second later each, until one ends"
  [what want files]
  (let [whole (records)]
    (loop [s 1]
      (let [[ended? out] (launch! s) lost (remove (records) whole)]
        (when (seq lost) (check! (str what ", killed after " s " s: the records that went") [] (vec (sort lost))))
        (cond ended? (do (println (str "     " what ": killed " (dec s) " times")) (check! what want out) (check! (str what ": the files compiled") files (loaded)))
              (< s 300) (recur (inc s))
              :else (check! (str what " ends") true false))))
    (check! (str what ": every definition has its record") [] (vec (remove (records) whole)))))

(put! "lib/shop/tax.vs" (str/replace tax "quot x 10" "quot x 5"))
(killed-over! "one body edited" "[tax 960]" #{"tax.vs" "cart.vs"})
(put! "lib/shop/price.vs" (str/replace price "'* 100" "'* 10"))
(killed-over! "a macro edited" "[tax 96]" #{"price.vs" "cart.vs"})
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
