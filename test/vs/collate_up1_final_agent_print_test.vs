(ns collate-up1-final-agent-print-test
  "UP1 final collation, C6 x D5. The literals work links the Throwable printer into a program only where the program can
   hold a Throwable (core.vs prog-h-pr-install!: a catch, an ex-info, a defrecord, vs.interop's load). The state work
   gives a program one more way: an agent's failed action, whose error the agent keeps (agent-error, the error
   handler's argument) with no catch of the program's. This program holds a Throwable only that way: no try, no
   ex-info, no defrecord, no Java spelling. Without prog-h-agent-fail's install, its str and pr-str are the error's
   state map, as a program that never installs prints one."
  (:require [clojure.test :refer [deftest is testing]]))

(def seen (atom nil))

(deftest an-agents-error-prints-as-a-throwable
  (testing "the error handler's argument"
    (let [a (agent 0 :error-handler (fn [_ e] (reset! seen [(str e) (pr-str e)])))]
      (send a (fn [_] (nth [] 0)))
      (is (re-find #"^java\.lang\.IndexOutOfBounds" (first @seen)))
      (is (re-find #"^#error \{\n :cause " (second @seen)))))
  (testing "agent-error"
    (let [a (agent 0)]
      (send a (fn [_] (nth [1] 3)))
      (let [e (agent-error a)]
        (is (re-find #"^java\.lang\.IndexOutOfBounds" (str e)))
        (is (re-find #"^#error \{\n :cause " (pr-str e)))
        (is (re-find #":via\n \[\{:type java\.lang\.IndexOutOfBounds" (pr-str e)))))))
