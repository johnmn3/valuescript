(ns library-records.driver
  "A library compiled for one program is not compiled for the next (src/vs/main/library_store.vs).
   Run: bin/vs run test/hosts/library-records/driver.vs

   Programs a and b, each in a folder of its own, use the library in lib/ (VS_LIB_ROOTS). What a launch compiled is the
   list its harvest leaves (<cache>/vs/run-records/…/harvest.loaded: `<forms no record holds> <file>`). The library is a
   copy under a path of its own, so no earlier run has compiled it.
   - a's first launch compiles the library and itself; b's compiles b alone, and answers the same;
   - shelf/local.vs has a letfn: its functions are named by their address in one compile, so its records are never shared
     and every program compiles it;
   - one function of the library edited: c compiles that one form of it, and answers with the edit;
   - d and e launched at once with a library no program has compiled: both answer; f then compiles f alone."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def home "test/hosts/library-records")
(def pwd (System/getenv "PWD"))
(def stamp (str "library-records-" (System/currentTimeMillis)))
(def dir (str "build/" stamp))
(def bad (atom 0))
(defn check! [what ok? shown] (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": " shown)))) (when-not ok? (swap! bad inc)))

(defn put! [f t] (fs/mkdirs (fs/dirname f)) (when-not (fs/write-file f t) (throw (ex-info (str "not written: " f) {}))))
(defn library! [n edit]
  (doseq [f ["util" "top" "local"]] (put! (str dir "/" n "/shelf/" f ".vs") (edit (fs/read-text (str home "/lib/shelf/" f ".vs"))))))
(defn program! [n] (put! (str dir "/" n "/" n ".vs") (str "(ns " n " (:require [shelf.top :as t] [shelf.local :as l]))\n(println (t/all-pairs) (t/size) (l/evens 6))\n")))

(defn launches
  "the programs ns started one right after the other, each with the library lib -> what each printed"
  [ns lib]
  (let [ids (mapv (fn [n] (h/proc-spawn [(str pwd "/bin/vs") "run" (str dir "/" n "/" n ".vs")]
                                        {:in :null :out :capture :err :capture :env {"VS_LIB_ROOTS" (str pwd "/" dir "/" lib)}})) ns)]
    (mapv (fn [id] (let [r (h/proc-wait id)] (when (not= 0 (:exit r)) (println (:err r))) (str/trim (:out r)))) ids)))
(defn launch [n lib] (first (launches [n] lib)))

(defn compiled
  "{file forms} of n's last harvest; the cache is outside what a program may open, so `find` and `cat` read it"
  [n]
  (let [sh (fn [& a] (:out (h/proc-run (vec a) {:in :null :out :capture :err :capture})))
        cache (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache"))
        f (str/trim (sh "find" (str cache "/vs/run-records") "-path" (str "*" stamp "%" n "%" n ".vs/harvest.loaded")))]
    (into {} (map (fn [l] (let [[k v] (str/split l #" ")] [(last (str/split v #"%")) (parse-long k)]))
                  (remove str/blank? (str/split-lines (if (= f "") "" (sh "cat" f))))))))

(def right "[[A! A!] [B! B!] [C! C!]] 6 true")
(def edited "[[A? A?] [B? B?] [C? C?]] 6 true")

(doseq [n ["a" "b" "c" "d" "e" "f"]] (program! n))
(library! "one" identity)
(let [o (launch "a" "one") c (compiled "a")]
  (check! "a answers" (= o right) o)
  (check! "a compiles the library and itself" (= (set (keys c)) #{"util.vs" "top.vs" "local.vs" "a.vs"}) c))
(let [o (launch "b" "one") c (compiled "b")]
  (check! "b answers" (= o right) o)
  (check! "b compiles b alone, and the file that names functions by address" (= (set (keys c)) #{"b.vs" "local.vs"}) c))
(library! "one" (fn [t] (str/replace t "\"!\"" "\"?\"")))
(let [o (launch "c" "one") c (compiled "c")]
  (check! "c answers with the edit" (= o edited) o)
  (check! "c compiles one form of the edited file" (= 1 (get c "util.vs")) c)
  (check! "c compiles no form of the other for its text" (= 0 (get c "top.vs" 0)) c))
(library! "two" identity)
(let [[d e] (launches ["d" "e"] "two") o (launch "f" "two") c (compiled "f")]
  (check! "d and e at once" (= [d e] [right right]) [d e])
  (check! "f answers" (= o right) o)
  (check! "f compiles f alone, and that file" (= (set (keys c)) #{"f.vs" "local.vs"}) c))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
