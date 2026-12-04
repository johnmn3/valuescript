(ns caps.main
  "docs/examples/caps: a program under a capability GRANT (capability plan §6.1). The grant names what the program may touch;
   a capability outside it is refused at startup, by name (§8.2 check-world!), before anything runs."
  (:require [clojure.string :as str]
            [vs.host.roots :as roots]))

(def grant
  "the grant: clocks, randomness and stdio — no network, no HTTP, no files"
  {:clock :system :random :system :stdio true})

(def r (roots/roots-from-grant grant :wasi))

(defn- check
  "check the program's required capabilities against the grant: prints granted or refused (the capability by name)"
  [label required]
  (try
    (roots/check-world! required r #{})
    (println (str label ": granted " (str/join " " (sort required))))
    0
    (catch Exception e
      (let [d (ex-data e)]
        (println (str label ": refused " (:capability d) " (" (:code d) ")"))
        1))))

(println (str "grant: " (str/join " " (sort (roots/granted-caps r)))))
(check "clock+random" #{"wasi:clocks/wall-clock" "wasi:random/random"})
(let [refused (check "http" #{"wasi:http/outgoing-handler"})]
  (System/exit (if (= 1 refused) 3 0)))
