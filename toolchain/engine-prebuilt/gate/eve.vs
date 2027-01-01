;; A program over eve, for the pack: the stream of eve's records it is linked against and the machine code of eve's
;; definitions are packed from this one's run, so a program over eve on a fresh install compiles its own definitions.
(ns eve-gate
  (:require [vs.atom :as ea]))

(def state (ea/atom {:n 0 :seen []}))
(dotimes [i 3] (swap! state (fn [m] (-> m (update :n inc) (update :seen conj i)))))
(let [got [(:n @state) (:seen @state)]]
  (println got)
  (when-not (= [3 [0 1 2]] got) (throw (ex-info "the program over eve answers wrong" {:got got}))))
