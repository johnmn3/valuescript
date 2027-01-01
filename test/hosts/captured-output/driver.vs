(ns captured-output.driver
  "A request reaches the host while the program's output is captured (src/vs/host.vs request!).
   Run: bin/vs run test/hosts/captured-output/driver.vs

   MEASURED before (2027-01-01): the request's frame went into the string `with-out-str` collects, no host answered it, and the
   program ended `the host closed before answering`."
  (:require [vs.host :as h]))

(def bad (atom 0))
(defn check [what want got]
  (when-not (= want got) (swap! bad inc))
  (println (str (if (= want got) "ok   " "FAIL ") what (if (= want got) "" (str ": " (pr-str got))))))

(defn run [] (let [r (h/proc-run ["sh" "-c" "echo from-the-child"] {:in :null :out :capture :err :capture})] [(:exit r) (:out r)]))
(check "a child run outside answers" [0 "from-the-child\n"] (run))
(def got (atom nil))
(check "what is captured is what was printed" "before\nafter\n" (with-out-str (println "before") (reset! got (run)) (println "after")))
(check "a child run while output is captured answers" [0 "from-the-child\n"] @got)
(check "and while it goes to *err*" [0 "from-the-child\n"] (binding [*out* *err*] (run)))
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
