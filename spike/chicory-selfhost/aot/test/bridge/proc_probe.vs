(ns proc-probe (:require [vs.host :as h]))
(println "served" (h/serves? :proc))
(let [r (h/proc-run ["sh" "-c" "echo out-$X; echo err >&2; exit 3"] {:env {:X "ok"} :out :capture :err :capture})]
  (println "run" (:exit r) (pr-str (:out r)) (pr-str (:err r))))
(let [r (h/proc-run ["cat"] {:in :text :in-text "héllo\n" :out :capture})]
  (println "cat" (:exit r) (pr-str (:out r))))
(let [r (h/proc-run ["pwd"] {:cwd "/tmp" :out :capture})]
  (println "cwd" (pr-str (:out r))))
(let [a (h/proc-spawn ["sh" "-c" "sleep 0.2; echo a"] {:out :capture})
      b (h/proc-spawn ["sh" "-c" "echo b; exit 5"] {:out :capture})
      x (h/proc-wait nil) y (h/proc-wait nil)]
  (println "spawn" (sort [(:exit x) (:exit y)]) (= #{a b} #{(:id x) (:id y)})))
(h/proc-run ["echo" "inherited"])
(let [r (try (h/proc-run ["no-such-cmd-xyz"]) (catch :default e (str "threw " (ex-message e))))] (println r))
(println "done")
