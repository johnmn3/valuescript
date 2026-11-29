;; vs-test-timeout: 180
(ns w3-fixture-keys-test
  "Wave-3 fixture: engine B's action keys for the miniature VS leg are the
   post-fix keys (mini.core 54dd4395…, mini.app 82f95ed6…). Engine A
   (rules_vs / host Bazel) is not reachable on this box. New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.build-engine :as eng]))

(defn- miniature-graph
  "the plan §4.2 VS-leg unit graph used to compute engine B's keys"
  []
  (-> (eng/empty-graph)
      (eng/add-unit 'mini.core :ns)
      (eng/add-unit 'mini.app :ns)
      (eng/add-unit 'mini.unused :ns)
      (eng/add-dep 'mini.app 'mini.core)
      (eng/set-digest 'mini.core "core-0")
      (eng/set-digest 'mini.app "app-0")
      (eng/set-digest 'mini.unused "unused-0")))

(deftest engine-b-keys-for-mini
  (testing "engine B's action keys for the miniature leaf edit are the post-fix keys"
    (let [actions (get-in (eng/edit (miniature-graph) #{'mini.core}
                                    {"test-fixtures/build/mini/src/mini/core.cljc" "core-src-1"}
                                    {'mini.core "core-1" 'mini.app "app-1"})
                          [:plan :actions])
          by (into {} (map (fn [a] [(:label a) a]) actions))]
      (is (= ['mini.core 'mini.app] (mapv :label actions)))
      (is (not (contains? (set (map :label actions)) 'mini.unused)))
      (is (= "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb" (:key (get by 'mini.core))))
      (is (= "82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0" (:key (get by 'mini.app))))
      (is (= ["core-1"] (get-in by ['mini.core :key-inputs :inputs])))
      (is (= ["core-1" "app-1"] (get-in by ['mini.app :key-inputs :inputs]))))))
