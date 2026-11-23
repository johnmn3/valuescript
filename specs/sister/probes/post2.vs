(ns post2.main
  "post1, step by step: each mailbox step printed, a throw reported with its message and data."
  (:require [cohost.bodies :as b]
            [vs.eve-disk :as ed]))

(defn step [label f]
  (try (let [v (f)] (println "STEP" label "OK") v)
       (catch Throwable e (println "STEP" label "THREW" (ex-message e) (pr-str (ex-data e))) nil)))

(let [root (System/getenv "SISTER_ROOT")
      d (step "join" #(ed/join! (str root "/mb/prog-0001")))
      a (step "named-atom" #(ed/named-atom d "cohost.bodies/inbox-teavm@mb/bodies"))
      _ (step "value-nil" #(ed/value a))
      _ (step "update-conj-int" #(ed/update! a (fnil conj []) 42))
      _ (step "update-conj-map" #(ed/update! a (fnil conj []) {:id "x" :from :vs}))
      _ (step "update-conj-sym" #(ed/update! a (fnil conj []) {:var 'cohost.teavm-sister/invoke-member}))
      _ (step "update-conj-args" #(ed/update! a (fnil conj []) {:args [{:op :static :class "java.lang.Long" :args [42]}]}))
      _ (println "INBOX" (pr-str (step "value" #(ed/value a))))
      mb (step "mailbox-atoms" #(b/mailbox-atoms root "mb" [:vs :teavm]))
      t (step "call-async" #(b/call-async mb :vs :teavm {:var 'cohost.teavm-sister/invoke-member :args [42]}))]
  (println "TICKET" (pr-str t)))
