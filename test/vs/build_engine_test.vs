(ns build-engine-test
  "W2-B gate suite for vs.build-engine (IMPL-PLAN §3.4 steps 1–3): the graph atom, dirty-set and pruning, the
   action plan and the Bazel-shaped action log. The pruning test is exact: edit a leaf form, the plan contains
   only its unit + true dependents. Synthetic graphs live here. The miniature fixture's VS leg lives under
   test-fixtures/build/ (plan §4.2) and is asserted in deftest miniature-vs-leg."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.build-engine :as eng]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-cas :as cas]))

(defn chain
  "a graph A → B → C (A depends on B depends on C) plus an unrelated unit U, with starting digests"
  []
  (let [g (-> (eng/empty-graph)
              (eng/add-unit :A :ns)
              (eng/add-unit :B :ns)
              (eng/add-unit :C :ns)
              (eng/add-unit :U :ns)
              (eng/add-dep :A :B)
              (eng/add-dep :B :C)
              (eng/set-digest :A "dig-A0")
              (eng/set-digest :B "dig-B0")
              (eng/set-digest :C "dig-C0")
              (eng/set-digest :U "dig-U0"))]
    g))

(deftest unit-defaults
  (testing "the unit defaults to :ns; :record and :lib are accepted; anything else is :invalid"
    (is (= :ns (eng/unit-kind nil)))
    (is (= :ns (eng/unit-kind :ns)))
    (is (= :record (eng/unit-kind :record)))
    (is (= :lib (eng/unit-kind :lib)))
    (is (= :invalid (eng/unit-kind :form)))))

(deftest graph-atom
  (testing "the engine is one atom; an add is a swap, not a second graph"
    (let [e (eng/engine)]
      (is (= (eng/empty-graph) @e))
      (swap! e eng/add-unit :leaf :ns)
      (is (= :ns (get-in @e [:units :leaf :kind])))
      (is (nil? (get-in (eng/empty-graph) [:units :leaf]))))))

(deftest derive-from-var-graph
  (testing "vars in one namespace share a unit; a cross-namespace ref becomes a unit edge; same-ns refs do not"
    (let [vg {:a/x #{:a/y :b/z} :a/y #{} :b/z #{} :c/w #{}}
          g  (eng/derive-unit-graph vg)]
      (is (= :ns (get-in g [:units :a :kind])))
      (is (= :ns (get-in g [:units :b :kind])))
      (is (= :ns (get-in g [:units :c :kind])))
      (is (= #{:b} (get-in g [:deps :a])))
      (is (= #{:a} (get-in g [:dependents :b])))
      (is (nil? (get-in g [:deps :c])))
      (is (nil? (get-in g [:dependents :c]))))))

(deftest dirty-set-is-reverse-transitive
  (testing "editing the leaf C dirties C and its dependents A and B, not the unrelated U"
    (let [g (chain)]
      (is (= #{:C :B :A} (eng/dirty-set g #{:C})))
      (is (= #{:U} (eng/dirty-set g #{:U})))
      (is (= #{:A} (eng/dirty-set g #{:A}))))))

(deftest pruning-edit-leaf-exact
  (testing "edit a leaf whose digest changes: the plan is exactly the leaf plus its true dependents, nothing else"
    (let [g  (chain)
          r  (eng/edit g #{:C} {"c.vs" "src-C1"} {:C "dig-C1" :B "dig-B1" :A "dig-A1"})
          ids (set (get-in r [:plan :units]))]
      (is (= #{:C :B :A} ids))
      (is (= #{:C :B :A} (:dirty r)))
      (is (= [:C :B :A] (get-in r [:plan :units])))
      (is (not (contains? ids :U)))))
  (testing "edit a leaf whose digest is unchanged: the plan is exactly that leaf; dependents are pruned"
    (let [g  (chain)
          r  (eng/edit g #{:C} {"c.vs" "src-C0"} {:C "dig-C0"})
          ids (set (get-in r [:plan :units]))]
      (is (= #{:C} ids))
      (is (= #{:C} (:dirty r)))
      (is (not (contains? ids :B)))
      (is (not (contains? ids :A)))
      (is (not (contains? ids :U)))))
  (testing "a diamond from the same leaf: all true dependents are planned, the unrelated unit is not"
    (let [g (-> (eng/empty-graph)
                (eng/add-unit :L :ns)
                (eng/add-unit :B :ns)
                (eng/add-unit :C :ns)
                (eng/add-unit :A :ns)
                (eng/add-unit :U :ns)
                (eng/add-dep :B :L)
                (eng/add-dep :C :L)
                (eng/add-dep :A :B)
                (eng/add-dep :A :C)
                (eng/set-digest :L "L0")
                (eng/set-digest :B "B0")
                (eng/set-digest :C "C0")
                (eng/set-digest :A "A0")
                (eng/set-digest :U "U0"))
          r (eng/edit g #{:L} {"l.vs" "src-L1"} {:L "L1" :B "B1" :C "C1" :A "A1"})
          ids (set (get-in r [:plan :units]))]
      (is (= #{:L :B :C :A} ids))
      (is (not (contains? ids :U)))
      (is (= :L (first (get-in r [:plan :units]))))
      (is (= :A (last (get-in r [:plan :units])))))))

(deftest action-plan-and-log
  (testing "a plan entry carries key-inputs and a W1-B action-key (seam :build-keys)"
    (let [g  (chain)
          r  (eng/edit g #{:C} {"c.vs" "src-C1"} {:C "dig-C1" :B "dig-B1" :A "dig-A1"})
          a  (first (get-in r [:plan :actions]))]
      (is (= :C (:unit a)))
      (is (string? (:key a)))
      (is (= 64 (count (:key a))))
      (is (= :build-keys (:key-seam a)))
      (is (= :vs (get-in a [:key-inputs :sister])))
      (is (= :ns (get-in a [:key-inputs :unit])))
      (is (not (contains? (:key-inputs a) :digest)))
      (is (= "dig-C1" (get-in r [:graph :units :C :digest])))))
  (testing "the action log is Bazel-shaped and is appended only for a completed outcome, not for a plan"
    (let [g  (chain)
          r  (eng/edit g #{:C} {} {:C "dig-C1"})
          g2 (eng/append-log (:graph r) :C nil 2 :built 12)
          e  (last (:log g2))]
      (is (= [] (:log (:graph r))))
      (is (= {:label :C :key nil :tier 2 :outcome :built :ms 12} e)))))

(defn- fan-in
  "unit :P depends on :A, :B and :C. dep-order is the add-dep order, a permutation of [:A :B :C].
   Digests are chosen so string-sort of the digests is not unit-id order."
  [dep-order]
  (let [g (-> (eng/empty-graph)
              (eng/add-unit :P :ns)
              (eng/add-unit :A :ns)
              (eng/add-unit :B :ns)
              (eng/add-unit :C :ns)
              (eng/set-digest :P "dig-P")
              (eng/set-digest :A "z-A")
              (eng/set-digest :B "m-B")
              (eng/set-digest :C "a-C"))]
    (reduce (fn [g d] (eng/add-dep g :P d)) g dep-order)))

(deftest key-inputs-shape-and-key-stability
  (testing ":inputs is dep digests in unit-id sort order, then the unit's own digest"
    (let [g  (fan-in [:C :A :B])
          ki (eng/key-inputs g :P)]
      (is (= ["z-A" "m-B" "a-C" "dig-P"] (:inputs ki)))
      (is (vector? (:inputs ki)))
      (is (every? string? (:inputs ki)))
      (is (not (contains? ki :digest)))))
  (testing "action-key is stable under dep-order permutation: same :inputs and same :key"
    (let [orders [[:A :B :C] [:C :A :B] [:B :C :A]]
          entries (mapv (fn [o] (eng/plan-entry (fan-in o) :P)) orders)
          ins     (mapv (fn [e] (get-in e [:key-inputs :inputs])) entries)
          keys    (mapv :key entries)]
      (is (apply = ins))
      (is (= ["z-A" "m-B" "a-C" "dig-P"] (first ins)))
      (is (apply = keys))
      (is (string? (first keys)))
      (is (= 64 (count (first keys)))))))

(defn miniature-graph
  "SYNTHETIC unit graph shaped like the miniature's VS leg (plan §4.2): mini.app (VS-only) depends on
   mini.core (the .cljc library). mini.unused is an unrelated VS unit in the same fixture.
   Java/Python/Go legs are present in the fixture tree and are not units of this VS-leg plan.
   Unit digests here are the placeholder strings \"core-0\" / \"app-0\" / \"unused-0\", not
   unit-digest of the real file bytes. Tests that use \"core-1\" / \"app-1\" with nil
   :rule/:tool/:cmd produce keys 54dd4395… / 82f95ed6… — those are not the real-fixture keys
   (mini.core 685f3ee9…, mini.app 4df24fa7…, which also require the VS-leg set-action fields)."
  []
  (-> (eng/empty-graph)
      (eng/add-unit 'mini.core :ns)
      (eng/add-unit 'mini.app :ns)
      (eng/add-unit 'mini.unused :ns)
      (eng/add-dep 'mini.app 'mini.core)
      (eng/set-digest 'mini.core "core-0")
      (eng/set-digest 'mini.app "app-0")
      (eng/set-digest 'mini.unused "unused-0")))

(deftest miniature-vs-leg
  (testing "edit the leaf form in mini.core: the plan is exactly mini.core plus mini.app, not mini.unused"
    (let [g  (miniature-graph)
          r  (eng/edit g #{'mini.core} {"test-fixtures/build/mini/src/mini/core.cljc" "core-src-1"}
                       {'mini.core "core-1" 'mini.app "app-1"})
          ids (set (get-in r [:plan :units]))]
      (is (= #{'mini.core 'mini.app} ids))
      (is (= ['mini.core 'mini.app] (get-in r [:plan :units])))
      (is (not (contains? ids 'mini.unused)))))
  (testing "edit mini.core with an unchanged digest: only that unit is planned"
    (let [g  (miniature-graph)
          r  (eng/edit g #{'mini.core} {"test-fixtures/build/mini/src/mini/core.cljc" "core-src-0"}
                       {'mini.core "core-0"})
          ids (set (get-in r [:plan :units]))]
      (is (= #{'mini.core} ids))
      (is (not (contains? ids 'mini.app)))
      (is (not (contains? ids 'mini.unused))))))

(defn- expected-log
  "the exact Bazel-shaped log for plan: one row per action, in plan order, with the given tier, outcome and ms"
  [plan tier outcome ms]
  (mapv (fn [a] (eng/log-entry (:label a) (:key a) tier outcome ms)) (:actions plan)))

(deftest scripted-session-action-log
  (testing "session 1: edit the miniature leaf; the action log equals the exact expected :built log"
    (let [src  {"test-fixtures/build/mini/src/mini/core.cljc" "core-src-1"}
          digs {'mini.core "core-1" 'mini.app "app-1"}
          r1   (eng/edit (miniature-graph) #{'mini.core} src digs)
          g1   (eng/settle-plan (:graph r1) (:plan r1) 0)
          log1 (:log g1)
          exp1 (expected-log (:plan r1) 2 :built 0)]
      (is (= ['mini.core 'mini.app] (get-in r1 [:plan :units])))
      (is (not (contains? (set (get-in r1 [:plan :units])) 'mini.unused)))
      (is (= exp1 log1))
      (is (= 2 (count log1)))
      (is (= 'mini.core (:label (nth log1 0))))
      (is (= 'mini.app (:label (nth log1 1))))
      (is (= :built (:outcome (nth log1 0))))
      (is (= :built (:outcome (nth log1 1))))
      (is (= 2 (:tier (nth log1 0))))
      (is (= 64 (count (:key (nth log1 0)))))
      (is (= 64 (count (:key (nth log1 1)))))))
  (testing "session 2: the identical edit, with session 1's :actions; the log proves every action is a hit"
    (let [src  {"test-fixtures/build/mini/src/mini/core.cljc" "core-src-1"}
          digs {'mini.core "core-1" 'mini.app "app-1"}
          r1   (eng/edit (miniature-graph) #{'mini.core} src digs)
          g1   (eng/settle-plan (:graph r1) (:plan r1) 0)
          r2   (eng/edit (assoc (miniature-graph) :actions (:actions g1)) #{'mini.core} src digs)
          g2   (eng/settle-plan (:graph r2) (:plan r2) 0)
          log2 (:log g2)
          exp2 (expected-log (:plan r2) 1 :hit 0)]
      (is (= (get-in r1 [:plan :units]) (get-in r2 [:plan :units])))
      (is (= (mapv :key (get-in r1 [:plan :actions]))
             (mapv :key (get-in r2 [:plan :actions]))))
      (is (= exp2 log2))
      (is (= 2 (count log2)))
      (is (every? (fn [e] (= :hit (:outcome e))) log2))
      (is (every? (fn [e] (= 1 (:tier e))) log2))
      (is (not (some (fn [e] (= 'mini.unused (:label e))) log2))))))

(def cas-root "/.vs-src-test/build-engine")

(defn- rm-rf!
  "remove file or directory p, recursively; missing is fine"
  [p]
  (let [r (wasi/path-filestat p)]
    (cond (number? r) nil
          (= 3 (.charCodeAt r 16)) (do (doseq [n (or (cas/list-dir p) [])] (rm-rf! (str p "/" n)))
                                       (wasi/path-remove-directory p))
          :else (wasi/path-unlink-file p))))

(defn- fresh-cas
  "a new W2-A disk-tier at cas-root (gitignored /.vs-src-test/), emptied first"
  []
  (rm-rf! cas-root)
  (cas/disk-tier cas-root))

(deftest scripted-session-cas-hits
  (testing "session 1 records outcomes to a W2-A disk CAS; session 2 is a fresh graph atom (no :actions)"
    (let [src  {"test-fixtures/build/mini/src/mini/core.cljc" "core-src-1"}
          digs {'mini.core "core-1" 'mini.app "app-1"}
          t    (fresh-cas)
          r1   (eng/edit (assoc (miniature-graph) :cas t) #{'mini.core} src digs)
          g1   (eng/settle-plan (:graph r1) (:plan r1) 0)
          log1 (:log g1)
          exp1 (expected-log (:plan r1) 2 :built 0)
          r2   (eng/edit (assoc (miniature-graph) :cas t) #{'mini.core} src digs)
          g2   (eng/settle-plan (:graph r2) (:plan r2) 0)
          log2 (:log g2)
          exp2 (expected-log (:plan r2) 2 :hit 0)
          k0   (:key (first (get-in r1 [:plan :actions])))
          k1   (:key (second (get-in r1 [:plan :actions])))]
      (is (= exp1 log1))
      (is (= :built (:outcome (nth log1 0))))
      (is (= :built (:outcome (nth log1 1))))
      (is (some? (cas/get-manifest t k0)))
      (is (some? (cas/get-manifest t k1)))
      (is (= {} (:actions (:graph r2))))
      (is (= (get-in r1 [:plan :units]) (get-in r2 [:plan :units])))
      (is (= (mapv :key (get-in r1 [:plan :actions]))
             (mapv :key (get-in r2 [:plan :actions]))))
      (is (= exp2 log2))
      (is (= 2 (count log2)))
      (is (every? (fn [e] (= :hit (:outcome e))) log2))
      (is (every? (fn [e] (= 2 (:tier e))) log2))
      (is (= k0 (:key (nth log2 0))))
      (is (= k1 (:key (nth log2 1))))
      (is (not (some (fn [e] (= 'mini.unused (:label e))) log2)))
      (rm-rf! cas-root))))

(deftest leaf-edit-rekeys-self-and-dependents
  (testing "SYNTHETIC placeholders core-1/app-1 (nil :rule/:tool/:cmd), not the real-fixture keys: two different leaf digests give different keys for the leaf and for each dependent"
    (let [plan-keys (fn [core-d app-d]
                      (let [r (eng/edit (miniature-graph) #{'mini.core}
                                        {"test-fixtures/build/mini/src/mini/core.cljc" "core-src"}
                                        {'mini.core core-d 'mini.app app-d})]
                        (mapv (fn [a] [(:label a) (:key a)]) (get-in r [:plan :actions]))))
          k1 (plan-keys "core-1" "app-1")
          k2 (plan-keys "core-2" "app-1")
          k3 (plan-keys "core-1" "app-2")]
      (is (= ['mini.core 'mini.app] (mapv first k1)))
      (is (= ['mini.core 'mini.app] (mapv first k2)))
      (is (not= (second (nth k1 0)) (second (nth k2 0))))
      (is (not= (second (nth k1 1)) (second (nth k2 1))))
      (is (not= (second (nth k1 1)) (second (nth k3 1))))
      (is (= 64 (count (second (nth k1 0)))))
      (is (= "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb" (second (nth k1 0))))
      (is (= "82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0" (second (nth k1 1)))))))

(defn- next-vg
  "var-graph vg with put applied: nil values remove the var, others replace its dep set"
  [vg put]
  (reduce (fn [m [v d]] (if (nil? d) (dissoc m v) (assoc m v (set d)))) vg put))

(deftest incremental-equals-full
  (testing "adds: a new def and a new cross-unit edge match a full re-derive"
    (let [vg {:a/x #{} :b/y #{}}
          g0 (eng/derive-unit-graph vg)
          put {:a/z #{:b/y}}
          gi (eng/apply-var-edit g0 put)
          gf (eng/derive-unit-graph (next-vg vg put))]
      (is (= (eng/unit-shape gf) (eng/unit-shape gi)))
      (is (= #{:b} (get-in gi [:deps :a])))
      (is (contains? (:vars gi) :a/z))))
  (testing "removes: dropping the only cross-unit ref drops the edge; equals a full re-derive"
    (let [vg {:a/x #{:b/y} :a/z #{} :b/y #{}}
          g0 (eng/derive-unit-graph vg)
          put {:a/x nil}
          gi (eng/apply-var-edit g0 put)
          gf (eng/derive-unit-graph (next-vg vg put))]
      (is (= (eng/unit-shape gf) (eng/unit-shape gi)))
      (is (nil? (get-in gi [:deps :a])))
      (is (not (contains? (:vars gi) :a/x)))
      (is (contains? (get-in gi [:units]) :a))))
  (testing "cross-unit edge moves: a ref that pointed at b now points at c"
    (let [vg {:a/x #{:b/y} :b/y #{} :c/w #{}}
          g0 (eng/derive-unit-graph vg)
          put {:a/x #{:c/w}}
          gi (eng/apply-var-edit g0 put)
          gf (eng/derive-unit-graph (next-vg vg put))]
      (is (= (eng/unit-shape gf) (eng/unit-shape gi)))
      (is (= #{:c} (get-in gi [:deps :a])))
      (is (nil? (get (:dependents gi) :b)))
      (is (= #{:a} (get-in gi [:dependents :c])))))
  (testing "unit creation: a def in a new namespace adds that unit"
    (let [vg {:a/x #{} :b/y #{}}
          g0 (eng/derive-unit-graph vg)
          put {:c/w #{:a/x}}
          gi (eng/apply-var-edit g0 put)
          gf (eng/derive-unit-graph (next-vg vg put))]
      (is (= (eng/unit-shape gf) (eng/unit-shape gi)))
      (is (contains? (:units gi) :c))
      (is (= #{:a} (get-in gi [:deps :c])))))
  (testing "unit deletion: removing the last def of a unit drops the unit and its edges"
    (let [vg {:a/x #{:c/w} :b/y #{} :c/w #{}}
          g0 (eng/derive-unit-graph vg)
          put {:c/w nil}
          gi (eng/apply-var-edit g0 put)
          gf (eng/derive-unit-graph (next-vg vg put))]
      (is (= (eng/unit-shape gf) (eng/unit-shape gi)))
      (is (not (contains? (:units gi) :c)))
      (is (nil? (get-in gi [:deps :a])))
      (is (contains? (:units gi) :a))))
  (testing "a mixed batch: add, remove, and move in one put equals a full re-derive"
    (let [vg {:a/x #{:b/y} :b/y #{} :c/w #{}}
          g0 (eng/derive-unit-graph vg)
          put {:a/x #{:c/w} :b/y nil :d/p #{:c/w}}
          gi (eng/apply-var-edit g0 put)
          gf (eng/derive-unit-graph (next-vg vg put))]
      (is (= (eng/unit-shape gf) (eng/unit-shape gi)))
      (is (not (contains? (:units gi) :b)))
      (is (contains? (:units gi) :d))
      (is (= #{:c} (get-in gi [:deps :a])))
      (is (= #{:c} (get-in gi [:deps :d]))))))

(deftest pruning-after-incremental
  (testing "after an incremental add in the leaf unit, edit-the-leaf pruning is still exact"
    (let [vg {:C/x #{} :B/y #{:C/x} :A/z #{:B/y} :U/w #{}}
          g0 (eng/set-digest
              (eng/set-digest
               (eng/set-digest
                (eng/set-digest (eng/derive-unit-graph vg) :A "A0")
                :B "B0")
               :C "C0")
              :U "U0")
          gi (eng/apply-var-edit g0 {:C/x2 #{}})
          r  (eng/edit gi #{:C} {"c.vs" "src-C1"} {:C "C1" :B "B1" :A "A1"})
          ids (set (get-in r [:plan :units]))]
      (is (= (eng/unit-shape (eng/derive-unit-graph (next-vg vg {:C/x2 #{}})))
             (eng/unit-shape gi)))
      (is (= #{:C :B :A} ids))
      (is (not (contains? ids :U)))))
  (testing "after an incremental add of a new dependent unit, that unit is in the leaf's plan"
    (let [vg {:C/x #{} :B/y #{:C/x} :A/z #{:B/y} :U/w #{}}
          g0 (eng/set-digest
              (eng/set-digest
               (eng/set-digest
                (eng/set-digest (eng/derive-unit-graph vg) :A "A0")
                :B "B0")
               :C "C0")
              :U "U0")
          gi (eng/apply-var-edit g0 {:D/p #{:C/x}})
          r  (eng/edit gi #{:C} {"c.vs" "src-C1"} {:C "C1" :B "B1" :A "A1" :D "D1"})
          ids (set (get-in r [:plan :units]))]
      (is (= #{:C :B :A :D} ids))
      (is (not (contains? ids :U)))
      (is (= :C (first (get-in r [:plan :units])))))))

(deftest own-digest-and-action-fields-in-the-key
  (testing "an edit to a unit with no deps changes its key (its own digest is one of its :inputs)"
    (let [g  (-> (eng/empty-graph) (eng/add-unit :L :ns))
          k1 (:key (first (get-in (eng/edit g #{:L} {} {:L "dig-L1"}) [:plan :actions])))
          k2 (:key (first (get-in (eng/edit g #{:L} {} {:L "dig-L2"}) [:plan :actions])))]
      (is (string? k1))
      (is (not= k1 k2))))
  (testing "set-action's fields are keyed: the plan's key is bk/action-key of the full action map"
    (let [fields {:rule :vs.session/eval-1 :tool {:id "builder" :digest "b1"} :cmd ["session" "eval"] :env {} :grant nil}
          g  (-> (eng/empty-graph) (eng/add-unit :L :ns) (eng/set-action :L fields))
          a  (first (get-in (eng/edit g #{:L} {} {:L "dig-L1"}) [:plan :actions]))
          b  (first (get-in (eng/edit (eng/set-action g :L (assoc-in fields [:tool :digest] "b2")) #{:L} {} {:L "dig-L1"})
                            [:plan :actions]))]
      (is (= :vs.session/eval-1 (get-in a [:key-inputs :rule])))
      (is (= ["session" "eval"] (get-in a [:key-inputs :cmd])))
      (is (= (bk/action-key (:key-inputs a)) (:key a)))
      (is (not= (:key a) (:key b))))))

(deftest told-outcomes
  (testing "settle-told logs the executor's tier and outcome and stores it in :actions"
    (let [g  (-> (eng/empty-graph) (eng/add-unit :L :ns))
          a  (first (get-in (eng/edit g #{:L} {} {:L "d"}) [:plan :actions]))
          g1 (eng/settle-told g a 3 :hit 5)]
      (is (= {:label :L :key (:key a) :tier 3 :outcome :hit :ms 5} (last (:log g1))))
      (is (= :hit (get-in g1 [:actions (:key a) :state])))))
  (testing ":diverged is an outcome, logged, and never reused as a hit by settle-action"
    (let [g  (-> (eng/empty-graph) (eng/add-unit :L :ns))
          a  (first (get-in (eng/edit g #{:L} {} {:L "d"}) [:plan :actions]))
          g1 (eng/settle-told g a 2 :diverged 5)
          g2 (eng/settle-action g1 a 0)]
      (is (contains? eng/outcomes :diverged))
      (is (= :diverged (:outcome (last (:log g1)))))
      (is (= :built (:outcome (last (:log g2)))))))
  (testing "an unknown outcome is refused"
    (is (thrown? Exception (eng/settle-told (eng/empty-graph) {:label :L :key "k"} 1 :maybe 0)))))

(deftest diverged-meets-the-cas
  (testing "a key settled :diverged is re-executed (:built), not a tier-2 CAS hit, and its CAS manifest is not overwritten"
    (let [t  (fresh-cas)
          g0 (assoc (-> (eng/empty-graph) (eng/add-unit :L :ns)) :cas t)
          a  (first (get-in (eng/edit g0 #{:L} {} {:L "d"}) [:plan :actions]))
          real (cas/record-action! t (:key-inputs a) 0 nil {"rows" "the real answer"})
          g1 (eng/settle-told g0 a 2 :diverged 5)
          g2 (eng/settle-action g1 a 0)]
      (is (= (:key a) (:key real)))
      (is (= :diverged (:outcome (last (:log g1)))))
      (is (= :built (:outcome (last (:log g2)))))
      (is (= real (cas/get-manifest t (:key a))))
      (rm-rf! cas-root)))
  (testing "a CAS hit is still a tier-2 hit for a key with no :actions state"
    (let [t  (fresh-cas)
          g0 (assoc (-> (eng/empty-graph) (eng/add-unit :L :ns)) :cas t)
          a  (first (get-in (eng/edit g0 #{:L} {} {:L "d"}) [:plan :actions]))
          _  (cas/record-action! t (:key-inputs a) 0 nil {"rows" "x"})
          g1 (eng/settle-action g0 a 0)]
      (is (= {:label :L :key (:key a) :tier 2 :outcome :hit :ms 0} (last (:log g1))))
      (rm-rf! cas-root))))
