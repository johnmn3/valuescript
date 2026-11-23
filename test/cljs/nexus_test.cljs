(ns nexus-test
    "Christian Johansen's nexus 2026.08.1 (vendored unmodified under vs/vendor/cljs/nexus — nexus.core, a .cljc read
   with :clj features): actions expand against the state the system yields into effects, effects run against the
   system, placeholders take their values from the dispatch data, errors are collected by phase, interceptors see
   every phase. nexus.core reads its config under keyword keys (:nexus/actions …) and an expansion must answer
   keyword-led actions (nexus.core/action?); the string config the retired vs.nexus port also accepted (Veil's
   \"nexus/actions\", [\"action/save\"]) has no upstream counterpart — real-libs-not-ports report, Unit 1."
    (:require [clojure.test :refer [deftest is]]
              [nexus.core :as nx]))

(def store (atom {:count 0}))

(def nexus
     {:nexus/system->state deref
      :nexus/actions {:counter/add (fn [state n] [[:effect/save [:count] (+ (:count state) n)]])
                      :counter/add-twice (fn [_ n] [[:counter/add n] [:counter/add n]])}
      :nexus/effects {:effect/save (fn [_ system path v] (swap! system assoc-in path v))}
      :nexus/placeholders {:event/value (fn [dispatch-data] (:value dispatch-data))}})

(deftest dispatch-actions
         (nx/dispatch nexus store {} [[:counter/add 2]])
         (is (= 2 (:count @store)))
         (nx/dispatch nexus store {:value 5} [[:counter/add [:event/value]]])
         (is (= 7 (:count @store)))
         (nx/dispatch nexus store {} [[:counter/add-twice 1]])          ; the second sees the first's effect
         (is (= 9 (:count @store)))
         (is (= [{:effect [:effect/save [:count] 10] :res {:count 10}}]
                (:results (nx/dispatch nexus store {} [[:counter/add 1]])))))

(deftest errors
         (let [r (nx/dispatch nexus store {} [[:no/such 1]])]
              (is (= 1 (count (:errors r))))
              (is (= :execute-effect (:phase (first (:errors r))))))
         (let [r (nx/dispatch (assoc-in nexus [:nexus/effects :effect/boom] (fn [& _] (throw (ex-info "boom" {}))))
                              store {} [[:effect/boom]])]
              (is (= "boom" (ex-message (:err (first (:errors r))))))))

(deftest interceptors
         (let [seen (atom [])
               cfg (assoc nexus :nexus/interceptors
                          [{:id :log
                            :before-action (fn [ctx] (swap! seen conj [:action (first (:action ctx))]) ctx)
                            :before-effect (fn [ctx] (swap! seen conj [:effect (first (:effect ctx))]) ctx)}])]
              (nx/dispatch cfg store {} [[:counter/add 1]])
              (is (= [[:action :counter/add] [:action :effect/save] [:effect :effect/save]] @seen))))
