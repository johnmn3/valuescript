(ns session.early
  "A first launch begins its compile session with VS's own core before it reads the program's sources (src/vs/main/run.vs
   early-session!, src/vs/main/open_session.vs), and what it writes is, file for file, what a launch writes whose session
   begins after them.
   Run: bin/vs run test/hosts/session/early.vs

   A program over a library of its own is launched for the first time; what stands for it in the cache is set aside, and it is
   launched for the first time again with a <tree>/partial of other texts in its place, which no early session is begun beside.
   Both answer the same, and diff -r finds nothing between the two trees. A program refused by the session, and one begun and
   killed, leave no session running."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def stamp (str "early-session-" (System/currentTimeMillis)))
(def dir (str "build/" stamp))
(def bad (atom 0))
(defn check! [what want got] (println (str (if (= want got) "ok   " "FAIL ") what (if (= want got) "" (str ": " (pr-str got) ", not " (pr-str want)))))
  (when-not (= want got) (swap! bad inc)))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(defn sh [& a] (:out (h/proc-run (vec a) {:in :null :out :capture :err :capture})))
(def cache (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")))
(defn tree [p] (str/trim (sh "find" (str cache "/vs/run-records") "-maxdepth" "2" "-name" (str "*" stamp "%" p))))
(defn launch! [secs p]
  (let [r (h/proc-run ["timeout" "-s" "KILL" (str secs) (str pwd "/bin/vs") "run" (str dir "/" p)]
                      {:in :null :out :capture :err :capture :env {"VS_LIB_ROOTS" (str pwd "/" dir "/lib") "VS_COMPOSE_TRACE" "1"}})]
    {:ended (= 0 (:exit r)) :out (str/trim (:out r)) :early (filterv (fn [l] (str/starts-with? l "SESSION-TRACE ")) (str/split-lines (:err r)))}))
(defn sessions "the sessions that run over this test's trees" [] (str/trim (sh "pgrep" "-f" (str "--dir .*" stamp ".*/work::/"))))

(put! "lib/shop/price.vs" "(ns shop.price (:require [clojure.string :as str]))\n(defmacro cents [x] (list '* 100 x))\n(defn of [x] (get {:tea 3 :cup 5} x))\n(defn shown [n] (str/upper-case (str \"n\" n)))\n(def shelf [:tea :cup])\n")
(put! "p.vs" "(ns p (:require [shop.price :as p]))\n(defn total [] (p/cents (reduce + (map p/of p/shelf))))\n(println (total) (p/shown (count p/shelf)))\n")

(let [a (launch! 600 "p.vs") t (tree "p.vs") kept (str t ".early")]
  (check! "the first launch answers" [true "800 N2"] [(:ended a) (:out a)])
  (check! "its session began with the core" ["SESSION-TRACE begun with core.vsrb" "SESSION-TRACE went on with rest.vsrb"] (:early a))
  (check! "none runs on" "" (sessions))
  (check! "nothing of it is left" "" (sh "find" t "-maxdepth" "1" "(" "-name" "session.out" "-o" "-name" "session.err" "-o" "-name" "work" ")"))
  (sh "mv" t kept)
  (sh "mkdir" t)
  (sh "cp" (str pwd "/" dir "/p.vs") (str t "/partial"))
  (let [b (launch! 600 "p.vs")]
    (check! "begun after the sources it answers the same" [true "800 N2"] [(:ended b) (:out b)])
    (check! "that one's session was not begun early" [] (:early b))
    (check! "the two trees are one" "" (sh "diff" "-r" kept t)))
  (sh "rm" "-rf" kept))

(put! "q.vs" "(ns q)\n(defn f [] (no-such-name 1))\n(println (f))\n")
(let [r (launch! 600 "q.vs")]
  (check! "a program the session refuses fails" false (:ended r))
  (check! "and leaves none running" "" (sessions)))
(put! "k.vs" "(ns k (:require [shop.price :as p]))\n(println (p/shown 7))\n")
(doseq [s [1 2 3]] (launch! s "k.vs"))
(h/proc-run ["sleep" "2"] {:in :null :out :null :err :null})
(check! "a launch killed in its first seconds leaves none running" "" (sessions))
(let [r (launch! 600 "k.vs")] (check! "and the next one answers" [true "N7"] [(:ended r) (:out r)]))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
