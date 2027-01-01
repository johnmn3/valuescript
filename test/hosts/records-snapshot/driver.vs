(ns records-snapshot.driver
  "The boot kept of a program started from its records (src/engine/aot/vs-embed-native-mesh.c, THE BOOT SNAPSHOT) answers
   what the boot answers.
   Run: bin/vs run test/hosts/records-snapshot/driver.vs

   The program's libraries are loaded once and their memory kept (<cache>/vs-hosts/vs-embed-native-mesh/<core>-p<records>-*.snap);
   its own file runs at every launch. shop/plain.vs only computes: the second launch has its boot from the snapshot. What
   a library reads of the world is read again at every launch, though its text is the same: a file (shop/file.vs), an
   environment variable (shop/env.vs), the clock (shop/clock.vs). An edit of a library is another boot; an edit of the
   program's own file is not, and another program over the same libraries starts from the boot the first one kept. MEASURED
   before (2026-12-31, usermanager after an edit of one of its functions): the boot was its whole run list's, and its libraries' forms
   ran again, 12 s."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir (str "build/records-snapshot-" (System/currentTimeMillis)))
(def bad (atom 0))
(defn check! [what ok? shown] (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": " (pr-str shown))))) (when-not ok? (swap! bad inc)))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(def cache (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")))
(defn snapshots [] (set (remove str/blank? (str/split-lines (:out (h/proc-run ["find" "-H" (str cache "/vs-hosts/vs-embed-native-mesh") "-name" "*-*.snap"] {:in :null :out :capture :err :capture}))))))
(defn launch [n var]
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/" n ".vs")] {:in :null :out :capture :err :capture :env {"SHOP_SIGN" var "VS_MESH_STATS" "1"}})]
    (if (= 0 (:exit r)) (str/trim (:out r)) (str "exit " (:exit r) " " (:err r)))))

;; its text is this run's: the boot the driver's last run kept would serve it
(put! "shop/plain.vs" (str "(ns shop.plain)\n(def run \"" dir "\")\n(defrecord Item [n p])\n(def items (atom {}))\n(defmulti kind :n)\n(defmethod kind :tea [_] :drink)\n(doseq [i (range 100)] (swap! items assoc i (->Item (if (even? i) :tea :cup) (* i i))))\n(def total (reduce + (map :p (vals @items))))\n"))
(put! "plain.vs" "(ns plain (:require [shop.plain :as s]))\n(swap! s/items assoc :mine 1)\n(println s/total (count @s/items) (s/kind (get @s/items 4)) (instance? shop.plain.Item (get @s/items 5)))\n")
(def right "328350 101 :drink true")
(let [was (snapshots) one (launch "plain" "") now (snapshots) two (launch "plain" "") three (launch "plain" "")]
  (check! "the first launch" (= one right) one)
  (check! "it kept its boot" (< (count was) (count now)) [(count was) (count now)])
  (check! "two launches from the kept boot" (= [two three] [right right]) [two three])
  (check! "which wrote no other" (= now (snapshots)) (- (count (snapshots)) (count now))))
;; the first records of a run list are the boot's name (THE FIRST RECORDS): what stands after them may be anything
(defn from "[what the program prints, its records whose run was kept, a snapshot more?]; env: variables besides" [n & [env]]
  (let [was (snapshots) r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/" n ".vs")] {:in :null :out :capture :err :capture :env (merge {"SHOP_SIGN" "" "VS_MESH_STATS" "1"} env)})
        [_ k] (re-find #"from the kept boot of the first ([0-9]+) of" (:err r))]
    [(if (= 0 (:exit r)) (str/trim (:out r)) (str "exit " (:exit r) " " (:err r))) k (not= was (snapshots))]))
(let [[a k new?] (from "plain")
      kept (fn [what want n] (let [r (from n)] (check! what (= r [want k false]) [r k])))]
  (check! "how many records it holds" (and (= a right) (some? k) (not new?)) [a k new?])
  ;; MEASURED before (2026-12-31): a boot was keyed by every variable there is, so another terminal or folder ran it again
  (let [r (from "plain" {"SHOP_UNREAD" "1"})] (check! "a variable it did not read is another's" (= r [right k false]) r))
  (put! "reads.vs" "(ns reads (:require [shop.plain :as s]))\n(println (count @s/items) (System/getenv \"SHOP_UNREAD\"))\n")
  (let [r (mapv (fn [v] (from "reads" {"SHOP_UNREAD" v})) ["1" "2"])] (check! "and the program reads this launch's" (= r [["100 1" k false] ["100 2" k false]]) r))
  (put! "plain.vs" "(ns plain (:require [shop.plain :as s]))\n(defn twice [f] (fn [x] (f (f x))))\n(defn add [n & more] (fn [x] (apply + x n more)))\n(swap! s/items assoc :mine 1 :yours 2)\n(println s/total (count @s/items) ((twice (add 1 2)) 10) (s/kind (get @s/items 4)))\n")
  (kept "the program's own file, edited" "328350 102 16 :drink" "plain")
  (kept "and launched again" "328350 102 16 :drink" "plain")
  (put! "other.vs" "(ns other (:require [shop.plain :as s]))\n(defn sum [xs] (reduce + 0 (map :p xs)))\n(def third (nth (sort (keys @s/items)) 2))\n(println (sum (vals @s/items)) third (s/kind (s/->Item :tea 0)) (= (s/->Item :tea 0) (get @s/items 0)))\n")
  (kept "another program over the same library" "328350 2 :drink true" "other")
  (kept "and the first one again" "328350 102 16 :drink" "plain")
  ;; a library after the shared one: its records are run once more under the boot's rules, and its boot is kept too
  (put! "shop/more.vs" (str "(ns shop.more (:require [shop.plain :as s]))\n(def run \"" dir "\")\n(defn half [x] (quot x 2))\n(def halves (mapv (fn [i] (half (:p (get @s/items i)))) (range 5)))\n"))
  (put! "more.vs" "(ns more (:require [shop.plain :as s] [shop.more :as m]))\n(println m/halves (count @s/items))\n")
  (let [[a ka new?] (from "more") [b kb again?] (from "more")]
    (check! "a library more" (and (= a b "[0 0 2 4 8] 100") (= ka k) new? (not again?) (> (parse-long kb) (parse-long k))) [a ka new? b kb again?]))
  ;; one that reads the clock ends the boot: what stood before it is still the first program's
  (put! "shop/late.vs" "(ns shop.late (:require [shop.plain :as s]))\n(def at (System/currentTimeMillis))\n(def n (count @s/items))\n")
  (put! "late.vs" "(ns late (:require [shop.late :as l]))\n(println l/n (< (- (System/currentTimeMillis) l/at) 3000))\n")
  (let [r (mapv (fn [_] (let [[a k2 _] (from "late")] [a (some? k2)])) (range 3))] (check! "a library that reads the clock after it" (= r [["100 true" true] ["100 true" true] ["100 true" true]]) r)))
(put! "shop/plain.vs" "(ns shop.plain)\n(defrecord Item [n p])\n(def items (atom {}))\n(defmulti kind :n)\n(defmethod kind :tea [_] :herb)\n(doseq [i (range 10)] (swap! items assoc i (->Item (if (even? i) :tea :cup) (* i i))))\n(def total (reduce + (map :p (vals @items))))\n")
(put! "plain.vs" "(ns plain (:require [shop.plain :as s]))\n(swap! s/items assoc :mine 1)\n(println s/total (count @s/items) (s/kind (get @s/items 4)) (instance? shop.plain.Item (get @s/items 5)))\n")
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
