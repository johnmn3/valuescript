(ns edit-plan.driver
  "An edit decides again only the file it is in, and what was built against it (src/vs/main/plan.vs).
   Run: bin/vs run test/hosts/edit-plan/driver.vs

   A program p over a library of its own, lib/shop/{price,tax,cart}.vs: cart calls both others, and a macro of price is
   used in cart. After each step the program's answer, the files its launch compiled (<cache>/vs/run-records/…/harvest.loaded,
   `<forms no record holds> <file>`) and the files it decided again (units/<file>.run is written anew):
   - a first launch compiles all four;
   - a file touched and not changed: nothing compiled, nothing decided;
   - one body edited: that file, one form of it, and the file whose function calls it (a caller is compiled against what it
     calls), no other; the program's own file edited: that file alone, and the files that stand are installed, one with a
     closure among them (MEASURED before, 2026-12-27: such a file ended the front with a NullPointerException);
   - a macro edited: its file and the file that used it, no other;
   - a body edited to call functions of the core that the edit before did not, twice, and back: the compile session, started
     before the plan with what the launch before gave it, is given the rest (run.vs ahead-start!, plan/takes-lacking);
   - a definition edited to throw at its load: the launch says so; the edit taken back: the right answer, that file alone;
   - a requirement added, and a file that now stands before another in the roots: decided as a first launch is, and right."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def stamp (str "edit-plan-" (System/currentTimeMillis)))
(def dir (str "build/" stamp))
(def bad (atom 0))
(defn check! [what want got] (println (str (if (= want got) "ok   " "FAIL ") what (if (= want got) "" (str ": " (pr-str got) ", not " (pr-str want)))))
  (when-not (= want got) (swap! bad inc)))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(defn sh [& a] (:out (h/proc-run (vec a) {:in :null :out :capture :err :capture})))
(def cache (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")))
(defn tree [] (str/trim (sh "find" (str cache "/vs/run-records") "-maxdepth" "2" "-name" (str "*" stamp "%p.vs"))))
(defn short-name [f] (last (str/split f #"%")))

(defn decided
  "{file inode} of the files' kept parts; the cache is outside what a program may open, so `find` reads it"
  []
  (let [t (tree)] (into {} (map (fn [l] (let [[i f] (str/split l #" ")] [(str/replace (short-name f) ".run" "") i]))
                                (remove str/blank? (str/split-lines (if (= t "") "" (sh "find" (str t "/units") "-name" "*.run" "-printf" "%i%T@ %f\n"))))))))

(defn launch!
  "[answer {file forms} compiled, the files decided again]"
  []
  (let [was (decided) t0 (tree) mark (when-not (= t0 "") (sh "find" (str t0 "/harvest.loaded") "-printf" "%i%T@"))
        r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/p.vs")] {:in :null :out :capture :err :capture :env {"VS_LIB_ROOTS" (str pwd "/" dir "/over:" pwd "/" dir "/lib")}})
        now (decided) t (tree) f (str t "/harvest.loaded")]
    [(if (= 0 (:exit r)) (str/trim (:out r)) [:exit (:exit r) (boolean (re-find #"not today" (:err r)))])
     (if (or (= t "") (= mark (sh "find" f "-printf" "%i%T@"))) {}
         (into {} (map (fn [l] (let [[k v] (str/split l #" ")] [(short-name v) (parse-long k)])) (remove str/blank? (str/split-lines (sh "cat" f))))))
     (set (keep (fn [[k i]] (when-not (= i (get was k)) k)) now))]))

(def price "(ns shop.price)\n(defmacro cents [x] (list '* 100 x))\n(defn of [x] (get {:tea 3 :cup 5} x))\n(def shelf [:tea :cup])\n")
(def tax "(ns shop.tax)\n(defn on [x] (quot x 10))\n(defn label [] (apply str (map (fn [c] (if (= c \\é) (str \"\" \\é \\ü \\ß) (str c))) \"tax\")))\n")
(def cart "(ns shop.cart (:require [shop.price :as p] [shop.tax :as t]))\n(defn total [] (let [s (p/cents (reduce + (map p/of p/shelf)))] [(t/label) (+ s (t/on s))]))\n")
(def p "(ns p (:require [shop.cart :as c]))\n(println (c/total))\n")

(put! "lib/shop/price.vs" price) (put! "lib/shop/tax.vs" tax) (put! "lib/shop/cart.vs" cart) (put! "p.vs" p) (put! "over/README" "")
(let [[a c _] (launch!)]
  (check! "first launch" "[tax 880]" a)
  (check! "it compiles every file" #{"price.vs" "tax.vs" "cart.vs" "p.vs"} (set (keys c))))
(put! "lib/shop/tax.vs" tax)
(check! "touched, not changed" ["[tax 880]" {} #{}] (launch!))
(put! "lib/shop/tax.vs" (str/replace tax "quot x 10" "quot x 5"))
(check! "one body edited" ["[tax 960]" {"tax.vs" 1 "cart.vs" 0} #{"tax.vs" "cart.vs"}] (launch!))
(put! "p.vs" (str/replace p "(println" "(println :total"))
(check! "the program's own file edited" [":total [tax 960]" {"p.vs" 1} #{"p.vs"}] (launch!))
(put! "p.vs" p)
(check! "and back" "[tax 960]" (first (launch!)))
(put! "lib/shop/price.vs" (str/replace price "'* 100" "'* 10"))
(check! "a macro edited" ["[tax 96]" {"price.vs" 1 "cart.vs" 0} #{"price.vs" "cart.vs"}] (launch!))
(put! "lib/shop/tax.vs" (str/replace tax "(defn label" "(throw (ex-info \"not today\" {}))\n(defn label"))
(check! "an edit that throws at its load" [:exit 1 true] (first (launch!)))
(put! "lib/shop/tax.vs" (str/replace tax "quot x 10" "quot x 5"))
(check! "taken back" "[tax 96]" (first (launch!)))
(put! "lib/shop/tax.vs" (str/replace tax "(quot x 10)" "(first (sort-by - (map (fn [y] (quot y 4)) [x])))"))
(check! "an edit that calls functions of the core the one before did not" ["[tax 100]" {"tax.vs" 1 "cart.vs" 0} #{"tax.vs" "cart.vs"}] (launch!))
(put! "lib/shop/tax.vs" (str/replace tax "(quot x 10)" "(apply max (keep (fn [y] (when (pos? y) (quot y 8))) (interleave [x] [0])))"))
(check! "and others again" ["[tax 90]" {"tax.vs" 1 "cart.vs" 0} #{"tax.vs" "cart.vs"}] (launch!))
(put! "lib/shop/tax.vs" (str/replace tax "quot x 10" "quot x 5"))
(check! "and none of them" "[tax 96]" (first (launch!)))
(put! "lib/shop/more.vs" "(ns shop.more)\n(defn less [x] (- x 1))\n")
(put! "lib/shop/tax.vs" "(ns shop.tax (:require [shop.more :as m]))\n(defn on [x] (m/less (quot x 5)))\n(defn label [] \"tax\")\n")
(check! "a requirement added" "[tax 95]" (first (launch!)))
(put! "lib/shop/none.vs" "(ns shop.none)\n")
(check! "a file nothing requires, in a folder of the plan" "[tax 95]" (first (launch!)))
(put! "over/shop/more.vs" "(ns shop.more)\n(defn less [x] (- x 6))\n")
(check! "a file that stands before another" "[tax 90]" (first (launch!)))
(check! "unchanged" ["[tax 90]" {} #{}] (launch!))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
