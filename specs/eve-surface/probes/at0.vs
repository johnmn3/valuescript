;; E4 (EVE-IN-LANDING-PLAN): the steps of (eve.atom/atom 0), each in its own try — where at.vs's AT-MAKE throws when
;; eve is served from its records (`nth: index out of bounds: 1`), the JVM answering an MmapAtom
(ns at0.main (:require [eve.atom :as ea]))
(defn run [f] (try [:ok (f)] (catch Throwable e [:throw (.getMessage e)])))
(defn show [label r] (println "AT0" label (pr-str (first r)) (if (= :ok (first r)) (pr-str (type (second r))) (second r))))
(show "parse" (run #(@#'eve.atom/parse-persistent-atom-args (list 0))))
(show "atom-name" (run #(@#'eve.atom/atom-name nil)))
(def d (run #(@#'eve.atom/resolve-heap-domain nil)))
(show "resolve-heap-domain" d)
(show "lookup-or-create" (run #(ea/lookup-or-create-mmap-atom! (second d) (@#'eve.atom/atom-name nil) 0)))
(show "atom" (run #(ea/atom 0)))
(show "atom-domain" (run #(ea/atom-domain 0)))
