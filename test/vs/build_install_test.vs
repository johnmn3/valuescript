(ns build-install-test
  "Item 11 (W6-A prep) suite for vs.build-install: the :reload switch (DP-3) and its resolution, the dependents an edit
   leaves pending, both behaviours on a crossing eval, the action-log proof that an unrelated namespace is untouched,
   and the reload text. The graph is the reload fixture's shape (test-fixtures/build/reload: rl.app requires rl.base;
   rl.other unrelated), built here so the suite needs no host."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.build-engine :as eng]
            [vs.build-install :as bi]))

(defn- g0 []
  (-> (eng/empty-graph)
      (eng/add-unit 'rl.base :ns) (eng/add-unit 'rl.app :ns) (eng/add-unit 'rl.other :ns)
      (eng/add-dep 'rl.app 'rl.base)
      (eng/set-digest 'rl.base "b0") (eng/set-digest 'rl.app "a0") (eng/set-digest 'rl.other "o0")))

(def nss ['rl.base 'rl.app 'rl.other])

(deftest the-switch
  (testing "the plan's working assumption is the default"
    (is (= :wait-crossing bi/default-policy))
    (is (= {:default :wait-crossing :source :plan :ns {}} (bi/config nil nil))))
  (testing "the project's :reload map, then the operator's switch"
    (is (= :proceed-stale (:default (bi/config {:default :proceed-stale} nil))))
    (is (= :project (:source (bi/config {:default :proceed-stale} nil))))
    (is (= :wait-crossing (:default (bi/config {:default :proceed-stale} "wait-crossing"))))
    (is (= :switch (:source (bi/config {:default :proceed-stale} ":wait-crossing"))))
    (is (= :proceed-stale (:default (bi/config nil :proceed-stale)))))
  (testing "a namespace's own entry wins over any default, the switch included"
    (let [c (bi/config {:default :wait-crossing 'rl.app :proceed-stale} "wait-crossing")]
      (is (= :proceed-stale (bi/policy-for c 'rl.app)))
      (is (= :wait-crossing (bi/policy-for c 'rl.other)))))
  (testing "names, not just keywords; anything else refuses"
    (is (= :proceed-stale (bi/policy-kw "proceed-stale")))
    (is (= :proceed-stale (bi/policy-kw " :proceed-stale ")))
    (is (nil? (bi/policy-kw nil)))
    (is (thrown? Exception (bi/policy-kw "wait")))
    (is (thrown? Exception (bi/policy-kw :reload-now)))
    (is (thrown? Exception (bi/config {:default :sometimes} nil)))))

(deftest install-leaves-dependents-pending
  (let [{st :state g :graph ins :install rl :reload} (bi/install (bi/empty-state) (g0) ['rl.base] {'rl.base "b1"})]
    (is (= ['rl.base] ins))
    (is (= ['rl.app] rl) "exactly the dependent")
    (is (= #{'rl.app} (set (keys (:pending st)))))
    (is (= 1 (:since (get (:pending st) 'rl.app))))
    (is (= "b1" (get-in g [:units 'rl.base :digest])))
    (is (= [{:ns 'rl.base :action :install :edit 1}] (:log st))))
  (testing "an unchanged digest prunes the dependents (engine B's change pruning)"
    (let [{rl :reload} (bi/install (bi/empty-state) (g0) ['rl.base] {'rl.base "b0"})]
      (is (= [] rl))))
  (testing "editing the unrelated namespace reloads nothing"
    (let [{rl :reload ins :install} (bi/install (bi/empty-state) (g0) ['rl.other] {'rl.other "o1"})]
      (is (= ['rl.other] ins))
      (is (= [] rl)))))

(deftest crossing
  (is (= #{'rl.app} (bi/crossed "(str (rl.app/go))" nss)))
  (is (= #{} (bi/crossed "(str (rl.other-x/go))" ['rl.other])) "a prefix is not a crossing")
  (is (= #{'rl.app 'rl.other} (bi/crossed "[(rl.app/go) (rl.other/ping)]" nss)))
  (is (= #{} (bi/crossed "(+ 1 2)" nss))))

(deftest wait-crossing
  (let [cfg (bi/config nil nil)
        {st :state g :graph} (bi/install (bi/empty-state) (g0) ['rl.base] {'rl.base "b1"})]
    (testing "a crossing eval reloads first, and carries no note"
      (let [d (bi/on-eval st cfg g #{'rl.app})]
        (is (= ['rl.app] (:reload-first d)))
        (is (= [] (:notes d)))))
    (testing "an unrelated eval proceeds: nothing to reload"
      (is (= {:reload-first [] :notes [] :stale []} (bi/on-eval st cfg g #{'rl.other})))
      (is (= {:reload-first [] :notes [] :stale []} (bi/on-eval st cfg g #{}))))
    (testing "after the reload: cleared, logged with its policy, rl.other never touched"
      (let [st2 (bi/reloaded st cfg ['rl.app])]
        (is (= {} (:pending st2)))
        (is (= {:ns 'rl.app :action :reload :policy :wait-crossing :edit 1} (last (:log st2))))
        (is (= #{'rl.base 'rl.app} (bi/touched st2)))
        (is (not (contains? (bi/touched st2) 'rl.other)))
        (is (= [] (bi/drain st2 g)))))))

(deftest proceed-stale
  (let [cfg (bi/config nil "proceed-stale")
        {st :state g :graph} (bi/install (bi/empty-state) (g0) ['rl.base] {'rl.base "b1"})]
    (testing "a crossing eval proceeds with a pending-reload note"
      (let [d (bi/on-eval st cfg g #{'rl.app})]
        (is (= [] (:reload-first d)))
        (is (= ['rl.app] (:stale d)))
        (is (= ["pending-reload: rl.app (stale since edit 1, after rl.base; policy :proceed-stale)"] (:notes d)))))
    (testing "the drain after the answer reloads it"
      (is (= ['rl.app] (bi/drain st g)))
      (let [st2 (bi/reloaded st cfg (bi/drain st g))]
        (is (= {} (:pending st2)))
        (is (= :proceed-stale (:policy (last (:log st2)))))
        (is (= {:reload-first [] :notes [] :stale []} (bi/on-eval st2 cfg g #{'rl.app})))))
    (testing "a second edit before the drain keeps one pending entry, the newer edit"
      (let [{st2 :state} (bi/install st g ['rl.base] {'rl.base "b2"})]
        (is (= 2 (:since (get (:pending st2) 'rl.app))))
        (is (= 1 (count (:pending st2))))))))

(deftest mixed-policies
  (testing "a :wait-crossing namespace reloads its pending :proceed-stale dependency first"
    (let [g (-> (g0) (eng/add-unit 'rl.top :ns) (eng/add-dep 'rl.top 'rl.app) (eng/set-digest 'rl.top "t0"))
          cfg (bi/config {:default :wait-crossing 'rl.app :proceed-stale} nil)
          {st :state g2 :graph rl :reload} (bi/install (bi/empty-state) g ['rl.base] {'rl.base "b1"})]
      (is (= ['rl.app 'rl.top] rl))
      (is (= ['rl.app 'rl.top] (:reload-first (bi/on-eval st cfg g2 #{'rl.top}))))
      (is (= [] (:notes (bi/on-eval st cfg g2 #{'rl.top}))))
      (testing "crossing only the :proceed-stale one: a note, no wait"
        (let [d (bi/on-eval st cfg g2 #{'rl.app})]
          (is (= [] (:reload-first d)))
          (is (= ['rl.app] (:stale d))))))))

(deftest reload-request-text
  (let [split (fn [t] ["(ns rl.app\n  {:vs/lang true}\n  (:require [rl.base]))" "(def derived (* 10 rl.base/base))" "(defn go [] derived)"])]
    (is (= "(in-ns 'rl.app)\n(def derived (* 10 rl.base/base))\n(defn go [] derived)"
           (bi/reload-text 'rl.app "ignored" split)))))

(def app-src "(ns rl.app\n  {:vs/lang true}\n  (:require [rl.base :as b] [rl.other]))\n\n(def derived (* 10 rl.base/base))\n\n(def twice (* 2 derived))\n\n(defn go [] derived)\n\n(def alias-use (inc b/base))\n\n(def unrelated (rl.other/ping))\n\n(def plain 7)\n")
(defn- split3 [t] (vec (remove (fn [f] (= f "")) (map clojure.string/trim (clojure.string/split t #"\n\n")))))

(deftest reload-scope
  (testing "captures: the forms naming the edited namespace (qualified or by alias), then the defs that use them; no defn"
    (is (= ["(def derived (* 10 rl.base/base))" "(def twice (* 2 derived))" "(def alias-use (inc b/base))"]
           (bi/capture-forms app-src ['rl.base] split3))))
  (testing "an edit of a namespace the dependent does not name captures nothing"
    (is (= [] (bi/capture-forms app-src ['rl.zzz] split3)))
    (is (nil? (bi/reload-payload :captures 'rl.app app-src ['rl.zzz] split3))))
  (testing "the aliases a ns form gives"
    (is (= {"rl.base" 'rl.base "b" 'rl.base} (bi/aliases "(ns rl.app (:require [rl.base :as b]))" ['rl.base]))))
  (testing "the payloads"
    (is (= "(in-ns 'rl.app)\n(def derived (* 10 rl.base/base))\n(def twice (* 2 derived))\n(def alias-use (inc b/base))"
           (bi/reload-payload :captures 'rl.app app-src ['rl.base] split3)))
    (is (clojure.string/starts-with? (bi/reload-payload :namespace 'rl.app app-src ['rl.base] split3)
                                     "(in-ns 'rl.app)\n(def derived (* 10 rl.base/base))\n(def twice"))
    (is (clojure.string/includes? (bi/reload-payload :namespace 'rl.app app-src ['rl.base] split3) "(defn go [] derived)"))))
