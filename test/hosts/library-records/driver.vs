(ns library-records.driver
  "A library compiled for one program is not compiled for the next (src/vs/main/library_store.vs).
   Run: bin/vs run test/hosts/library-records/driver.vs

   Programs a and b, each in a folder of its own, use the library in lib/ (VS_LIB_ROOTS). What a launch compiled is the
   list its harvest leaves (<cache>/vs/run-records/…/harvest.loaded: `<forms no record holds> <file>`). The library is a
   copy under a path of its own, so no earlier run has compiled it.
   - a's first launch compiles the library and itself; b's compiles b alone, and answers the same (shelf/local.vs has a
     letfn, whose functions are named by their form, so another program's are never taken for them);
   - j asks for the same functions of the library and has one of its own: the session that compiles it was started before its plan was
     made, with what b's was given of the library; c, over an edited library, starts its own;
   - one function of the library edited: c compiles that one form of it, and answers with the edit; b, launched again, which
     was started from what the store keeps of the library's files, compiles that form too;
   - the library as it was before: i takes the versions of its files that were built against each other, and compiles i alone;
   - d and e launched at once with a library no program has compiled: both answer; f then compiles f alone;
   - h has a file of its own, which loads before the library's protocol, and a type of that protocol: with the protocol's file
     compiled for g it compiles its own two files, and every record it makes is kept (it is not linked whole)."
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
  (doseq [f ["util" "top" "local" "source"]] (put! (str dir "/" n "/shelf/" f ".vs") (edit (fs/read-text (str home "/lib/shelf/" f ".vs"))))))
(defn program! [n] (put! (str dir "/" n "/" n ".vs") (str "(ns " n " (:require [shelf.top :as t] [shelf.local :as l]))\n(println (t/all-pairs) (t/size) (l/evens 6))\n")))
(defn own-file-first! "n has a file of its own, loaded before the library's, and extends the library's protocol" [n]
  (put! (str dir "/" n "/own.vs") "(ns own)\n(defn twice [x] (* 2 x))\n")
  (put! (str dir "/" n "/" n ".vs")
        (str "(ns " n " (:require [own :as o] [shelf.source :as s]))\n(defrecord Box [x] s/Source (held [_] (o/twice x)))\n(println (s/held (->Box 21)))\n")))

(def said "{program: what its last launch wrote on its standard error}" (atom {}))
(defn launches
  "the programs ns started one right after the other, each with the library lib -> what each printed"
  [ns lib]
  (let [ids (mapv (fn [n] (h/proc-spawn [(str pwd "/bin/vs") "run" (str dir "/" n "/" n ".vs")]
                                        {:in :null :out :capture :err :capture :env {"VS_LIB_ROOTS" (str pwd "/" dir "/" lib)}})) ns)]
    (mapv (fn [n id] (let [r (h/proc-wait id)] (swap! said assoc n (:err r)) (when (not= 0 (:exit r)) (println (:err r))) (str/trim (:out r)))) ns ids)))
(defn launch [n lib] (first (launches [n] lib)))

(defn kept
  "the text of the file f of n's run folder, or \"\"; the cache is outside what a program may open, so `find` and `cat` read it"
  [n f]
  (let [sh (fn [& a] (:out (h/proc-run (vec a) {:in :null :out :capture :err :capture})))
        cache (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache"))
        p (str/trim (sh "find" (str cache "/vs/run-records") "-path" (str "*" stamp "%" n "%" n ".vs/" f)))]
    (if (= p "") "" (sh "cat" p))))

(defn entries-kept
  "how many install entries the store keeps beside this library's records"
  []
  (let [cache (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache"))]
    (count (remove str/blank? (str/split-lines (:out (h/proc-run ["find" (str cache "/vs/library-records") "-path" (str "*" stamp "%*") "-name" "entry"]
                                                                 {:in :null :out :capture :err :capture})))))))

(defn laid-out? "was n's last launch started from what the store keeps of the library's files, none of their records read"
  [n] (str/includes? (kept n "steps") "library files laid out"))

(defn early? "was n's last compile done by the session started before its plan was made" [n] (str/includes? (kept n "steps") "to the one started ahead"))

(defn compiled
  "{file forms} of n's last harvest"
  [n]
  (into {} (map (fn [l] (let [[k v] (str/split l #" ")] [(last (str/split v #"%")) (parse-long k)]))
                (remove str/blank? (str/split-lines (kept n "harvest.loaded"))))))

(def right "[[A! A!] [B! B!] [C! C!]] 6 true")
(def edited "[[A? A?] [B? B?] [C? C?]] 6 true")

(doseq [n ["a" "b" "c" "d" "e" "f" "i"]] (program! n))
(put! (str dir "/j/j.vs") "(ns j (:require [shelf.top :as t] [shelf.local :as l]))\n(defn- more [x] (inc (* 2 x)))\n(println (t/all-pairs) (t/size) (l/evens 4) (more 3))\n")
(library! "one" identity)
(let [o (launch "a" "one") c (compiled "a")]
  (check! "a answers" (= o right) o)
  (check! "a compiles the library and itself" (= (set (keys c)) #{"util.vs" "top.vs" "local.vs" "a.vs"}) c))
(let [o (launch "b" "one") c (compiled "b")]
  (check! "b answers" (= o right) o)
  (check! "b compiles b alone" (= (set (keys c)) #{"b.vs"}) c)
  (check! "b starts from the library's kept parts" (laid-out? "b") (kept "b" "steps"))
  (check! "the store keeps the install entries b made" (pos? (entries-kept)) (entries-kept)))
(let [o (launch "j" "one") c (compiled "j")]
  (check! "j answers" (= o "[[A! A!] [B! B!] [C! C!]] 6 true 7") o)
  (check! "j compiles j alone" (= (set (keys c)) #{"j.vs"}) c)
  (check! "j's session was started before its plan was made" (and (early? "j") (not (early? "b"))) (kept "j" "steps")))
(library! "one" (fn [t] (str/replace t "\"!\"" "\"?\"")))
(let [o (launch "c" "one") c (compiled "c")]
  (check! "c answers with the edit" (= o edited) o)
  (check! "c compiles one form of the edited file" (= 1 (get c "util.vs")) c)
  (check! "c's session is its own" (not (early? "c")) (kept "c" "steps"))
  (check! "c compiles no form of the other for its text" (= 0 (get c "top.vs" 0)) c))
(let [o (launch "b" "one") c (compiled "b")]
  (check! "b answers with the edit" (= o edited) o)
  (check! "b compiles one form of the edited file" (= 1 (get c "util.vs")) c))
(library! "one" identity)
(let [o (launch "i" "one") c (compiled "i")]
  (check! "i answers as before the edit" (= o right) o)
  (check! "i compiles i alone" (= (set (keys c)) #{"i.vs"}) c)
  (check! "i starts from the library's kept parts" (laid-out? "i") (kept "i" "steps")))
(library! "two" identity)
(let [[d e] (launches ["d" "e"] "two") o (launch "f" "two") c (compiled "f")]
  (check! "d and e at once" (= [d e] [right right]) [d e])
  (check! "f answers" (= o right) o)
  (check! "f compiles f alone" (= (set (keys c)) #{"f.vs"}) c)
  (check! "f starts from the library's kept parts" (laid-out? "f") (kept "f" "steps")))
(doseq [n ["g" "h"]] (own-file-first! n))
(let [o (launch "g" "two")] (check! "g answers" (= o "42") o))
(let [o (launch "h" "two") c (compiled "h")]
  (check! "h answers" (= o "42") o)
  (check! "h compiles its own two files" (= (set (keys c)) #{"own.vs" "h.vs"}) c)
  (check! "every record h makes is kept" (not (str/includes? (get @said "h") "linked whole")) (get @said "h")))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
