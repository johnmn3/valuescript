(ns records-snapshot.driver
  "The boot kept of a program started from its records (src/engine/aot/vs-embed-native-mesh.c, THE BOOT SNAPSHOT) answers
   what the boot answers.
   Run: bin/vs run test/hosts/records-snapshot/driver.vs

   The program's libraries are loaded once and their memory kept (<cache>/vs-hosts/vs-embed-native-mesh/<core>-<run list>-*.snap);
   its own file runs at every launch. shop/plain.vs only computes: the second launch has its boot from the snapshot. What
   a library reads of the world is read again at every launch, though its text is the same: a file (shop/file.vs), an
   environment variable (shop/env.vs), the clock (shop/clock.vs). An edit of a library is another run list, so another boot."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir (str "build/records-snapshot-" (System/currentTimeMillis)))
(def bad (atom 0))
(defn check! [what ok? shown] (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": " (pr-str shown))))) (when-not ok? (swap! bad inc)))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(def cache (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")))
(defn snapshots [] (set (remove str/blank? (str/split-lines (:out (h/proc-run ["find" (str cache "/vs-hosts/vs-embed-native-mesh") "-name" "*-*.snap"] {:in :null :out :capture :err :capture}))))))
(defn launch [n var]
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/" n ".vs")] {:in :null :out :capture :err :capture :env {"SHOP_SIGN" var}})]
    (if (= 0 (:exit r)) (str/trim (:out r)) (str "exit " (:exit r) " " (:err r)))))

(put! "shop/plain.vs" "(ns shop.plain)\n(defrecord Item [n p])\n(def items (atom {}))\n(defmulti kind :n)\n(defmethod kind :tea [_] :drink)\n(doseq [i (range 100)] (swap! items assoc i (->Item (if (even? i) :tea :cup) (* i i))))\n(def total (reduce + (map :p (vals @items))))\n")
(put! "plain.vs" "(ns plain (:require [shop.plain :as s]))\n(swap! s/items assoc :mine 1)\n(println s/total (count @s/items) (s/kind (get @s/items 4)) (instance? shop.plain.Item (get @s/items 5)))\n")
(def right "328350 101 :drink true")
(let [was (snapshots) one (launch "plain" "") now (snapshots) two (launch "plain" "") three (launch "plain" "")]
  (check! "the first launch" (= one right) one)
  (check! "it kept its boot" (< (count was) (count now)) [(count was) (count now)])
  (check! "two launches from the kept boot" (= [two three] [right right]) [two three])
  (check! "which wrote no other" (= now (snapshots)) (- (count (snapshots)) (count now))))
(put! "shop/plain.vs" "(ns shop.plain)\n(defrecord Item [n p])\n(def items (atom {}))\n(defmulti kind :n)\n(defmethod kind :tea [_] :herb)\n(doseq [i (range 10)] (swap! items assoc i (->Item (if (even? i) :tea :cup) (* i i))))\n(def total (reduce + (map :p (vals @items))))\n")
(let [a (launch "plain" "") b (launch "plain" "")] (check! "an edited library, twice" (= [a b] ["285 11 :herb true" "285 11 :herb true"]) [a b]))

(put! "sign.txt" "open")
(put! "shop/file.vs" (str "(ns shop.file)\n(def sign (slurp \"" dir "/sign.txt\"))\n"))
(put! "file.vs" "(ns file (:require [shop.file :as s]))\n(println s/sign)\n")
(let [a (launch "file" "") b (launch "file" "") _ (put! "sign.txt" "shut") c (launch "file" "")] (check! "a file a library reads" (= [a b c] ["open" "open" "shut"]) [a b c]))
(put! "shop/env.vs" "(ns shop.env)\n(def sign (System/getenv \"SHOP_SIGN\"))\n")
(put! "env.vs" "(ns env (:require [shop.env :as s]))\n(println s/sign)\n")
(let [a (launch "env" "open") b (launch "env" "open") c (launch "env" "shut")] (check! "a variable a library reads" (= [a b c] ["open" "open" "shut"]) [a b c]))
(put! "shop/clock.vs" "(ns shop.clock)\n(def started (System/currentTimeMillis))\n")
(put! "clock.vs" "(ns clock (:require [shop.clock :as s]))\n(println (< (- (System/currentTimeMillis) s/started) 3000) s/started)\n")
(let [a (launch "clock" "") b (launch "clock" "")] (check! "the clock a library reads" (and (str/starts-with? a "true") (str/starts-with? b "true") (not= a b)) [a b]))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
