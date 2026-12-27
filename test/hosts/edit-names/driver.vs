(ns edit-names.driver
  "A file that takes names of one that stands is compiled alone, whichever way it takes them; a launch stopped in its
   harvest costs the next one nothing that stood (src/vs/main/run.vs names-given, meaning-check!).
   Run: bin/vs run test/hosts/edit-names/driver.vs

   A library shop.util (functions, a dynamic var, a value, a macro, a protocol) and five files that use it: :refer :all, :use,
   :refer [names], :as, and :use :only beside a name of its own. Each is edited alone: the answer is right, and its launch
   compiled that file and no other. MEASURED before (2026-12-27, the first of them): `Unable to resolve symbol: wrap in this
   context`, and the program was linked whole, 232 s.
   The records of a file that comes back to its first text are the ones of the first launch, byte for byte: what a session
   is given of a file that stands is what a session that compiled it holds.
   Then an edit whose launch is killed while its session compiles; the next launch compiles that file and no other."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def stamp (str "edit-names-" (System/currentTimeMillis)))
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

(def files
  {"util" "(ns shop.util)\n(defmacro twice [x] (list '* 2 x))\n(def ^:dynamic *open* \"<\")\n(def close \">\")\n(defn- hidden [x] (+ x 1))\n(defn wrap [x & more] (str *open* (apply str x more) close (hidden 1)))\n(defn pair ([x] (pair x x)) ([x y] [x y]))\n(defprotocol Shape (area [s] [s k]))\n"
   "whole" "(ns shop.whole (:require [shop.util :refer :all]))\n(defn show [x] (wrap (twice x) (pair \"w\")))\n(defn both [] (binding [*open* \"[\"] (mapv wrap [1 2])))\n(deftype Sq [n] Shape (area [_] (* n n)) (area [_ k] (* k n n)))\n(defn size [n] [(area (->Sq n)) (area (->Sq n) 2) (map pair [1])])\n"
   "used" "(ns shop.used (:use shop.util))\n(defn shown [] (wrap \"u\"))\n"
   "listed" "(ns shop.listed (:require [shop.util :refer [wrap twice pair *open*]]))\n(defn shown [x] [(wrap (twice x)) (binding [*open* \"(\"] (pair (wrap x) \"l\"))])\n"
   "named" "(ns shop.named (:require [shop.util :as s]))\n(defn shown [x] [(s/wrap (s/twice x)) (map s/pair [x]) (binding [s/*open* \"{\"] (s/wrap \"n\"))])\n"
   "only" "(ns shop.only (:use [shop.util :only [wrap twice]]))\n(defn pair [x] [:mine x])\n(defn shown [x] [(wrap (twice x)) (pair \"o\")])\n"})
(def p "(ns p (:require [shop.whole :as w] [shop.used :as u] [shop.listed :as l] [shop.named :as n] [shop.only :as o]))\n(println (w/show 4) (w/both) (w/size 3) (u/shown) (l/shown 2) (n/shown 3) (o/shown 5))\n")
(def answer "<8[\"w\" \"w\"]>2 [[1>2 [2>2] [9 18 ([1 1])] <u>2 [<4>2 [(2>2 l]] [<6>2 ([3 3]) {n>2] [<10>2 [:mine o]]")
(defn put-lib! [f] (put! (str "lib/shop/" f ".vs") (get files f)))
(defn record-sums "each record of the library file f and what it holds" [f]
  (sh "find" (str (tree) "/records/shop." f) "-name" "record" "-exec" "sha1sum" "{}" "+"))
(def edits [["whole" "w"] ["used" "u"] ["listed" "l"] ["named" "n"] ["only" "o"]])

(doseq [f (keys files)] (put-lib! f))
(put! "p.vs" p)
(check! "first launch" answer (first (launch!)))
(def sums (into {} (map (fn [[f _]] [f (record-sums f)]) edits)))
(doseq [[f x] edits]
  (put! (str "lib/shop/" f ".vs") (str/replace (get files f) (str "\"" x "\"") (str "\"" x "!\"")))
  (let [[a c _] (launch!)]
    (check! (str f " edited") [true (hash-set (str f ".vs"))] [(and (string? a) (str/includes? a (str x "!"))) (set (keys c))])))
(doseq [[f _] edits] (put-lib! f))
(let [[a c _] (launch!)]
  (check! "all five back" [answer (set (map (fn [[f _]] (str f ".vs")) edits))] [a (set (keys c))]))
(doseq [[f _] edits] (check! (str f "'s records are the first launch's") true (= (get sums f) (record-sums f))))

;; a launch killed in its harvest: its session has a folder (<tree>/work) and has written the program's file nowhere
(put! "lib/shop/used.vs" (str/replace (get files "used") "\"u\"" "\"killed\""))
(let [was (sh "find" (str (tree) "/records") "-name" "record" "-exec" "sha1sum" "{}" "+")
      c (h/proc-spawn [(str pwd "/bin/vs") "run" (str dir "/p.vs")]
                      {:in :null :out :null :err :null :session true :env {"VS_LIB_ROOTS" (str pwd "/" dir "/over:" pwd "/" dir "/lib")}})
      begun? (loop [n 0]
               (cond (str/includes? (sh "find" (str (tree) "/work") "-name" "*used.vs") "used.vs") true
                     (> n 600) false
                     :else (do (Thread/sleep 100) (recur (inc n)))))]
  (h/proc-kill c)
  (h/proc-wait c)
  (check! "a launch killed in its harvest" [true true] [begun? (= was (sh "find" (str (tree) "/records") "-name" "record" "-exec" "sha1sum" "{}" "+"))]))
(let [[a c _] (launch!)]
  (check! "the next compiles that file alone" [(str/replace answer "<u>" "<killed>") #{"used.vs"}] [a (set (keys c))]))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
