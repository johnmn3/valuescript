(ns session-hook-test
  "vs.toolchain.session-hook — the W2-C hook over the real engine (vs.build-engine), CAS (vs.toolchain.build-cas) and keys
   (vs.toolchain.build-keys), in memory and on a scratch disk tier: a build request plans one action for its namespace,
   any other request none; an identical session replays identical keys and every action hits (tier named); an edit
   re-plans its own namespace's action and nothing unrelated; the clock's fields stay out of the output."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.session-hook :as hook]
            [vs.build-engine :as eng]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-cas :as cas]))

(def root (str (or (System/getenv "TMPDIR") "/tmp") "/session-hook-test-" (System/currentTimeMillis)))

(defn- session [h reqs]
  (mapv (fn [[op x]]
          (let [looked (hook/lookups h (hook/plan! h op x))]
            (mapv (fn [l] (read-string (subs l 4))) (hook/done! h looked [(str "V 1 2 3 4 5 " (count x) " -") "T 9 9 9" "D 1 1 0 2 77 3 -"] 5))))
        reqs))

(def mini [["eval" "(ns w2c.mini)"] ["eval" "(defn bump [x] (+ x 1))"] ["eval" "(defn twice [x] (bump (bump x)))"]
           ["eval" "(twice 40)"] ["stat" ""]])

(deftest plan-shapes
  (let [h (hook/open {:on true :cas-root (str root "-a") :builder-digest "b"})]
    (is (nil? (hook/open {:on false})))
    (is (= 1 (count (hook/plan! h "eval" "(ns m)"))))
    (is (= "m" (:label (first (hook/plan! h "eval" "(def a 1)")))))
    (is (= [] (hook/plan! h "stat" "")))
    (is (= [] (hook/plan! h "dump" "")))
    (is (= 64 (count (:key (first (hook/plan! h "eval" "1"))))))))

(deftest replay-hits
  (let [r1 (session (hook/open {:on true :cas-root (str root "-b") :builder-digest "b"}) mini)
        h2 (hook/open {:on true :cas-root (str root "-b") :builder-digest "b"})
        r2 (session h2 mini)]
    (testing "run 1: one :built action a build request, none for stat"
      (is (= [[:built] [:built] [:built] [:built] []] (mapv (fn [x] (mapv :outcome x)) r1)))
      (is (= [[2] [2] [2] [2] []] (mapv (fn [x] (mapv :tier x)) r1))))
    (testing "run 2, a new process over the same tier 2: the same keys, every action a tier-2 hit"
      (is (= (mapv (fn [x] (mapv :key x)) r1) (mapv (fn [x] (mapv :key x)) r2)))
      (is (= [[:hit] [:hit] [:hit] [:hit] []] (mapv (fn [x] (mapv :outcome x)) r2)))
      (is (= [[2] [2] [2] [2] []] (mapv (fn [x] (mapv :tier x)) r2)))
      (is (= {:actions 4 :built 0 :hit 4 :diverged 0 :t1 0 :t2 4 :t3 0} (hook/summary h2))))
    (testing "an edit: the earlier forms hit, the edited form and those after it are built"
      (let [r3 (session (hook/open {:on true :cas-root (str root "-b") :builder-digest "b"})
                        (assoc mini 1 ["eval" "(defn bump [x] (+ x 2))"]))]
        (is (= [[:hit] [:built] [:built] [:built] []] (mapv (fn [x] (mapv :outcome x)) r3)))))
    (testing "another builder is another key"
      (let [r4 (session (hook/open {:on true :cas-root (str root "-b") :builder-digest "c"}) mini)]
        (is (= [[:built] [:built] [:built] [:built] []] (mapv (fn [x] (mapv :outcome x)) r4)))))))

(deftest output-bytes
  (is (= "V 7 2803 342 3181 2305 _ -\nP 7 1 -\nD 7 1 0 2305 _ 3182 -\n"
         (hook/output-bytes ["V 7 2803 342 3181 2305 5188 -" "T 7 2803 762 35 4400 2305 -" "P 7 1 -" "D 7 1 0 2305 5325 3182 -"])))
  (is (= (hook/output-bytes ["V 2 1 2 3 4 10425 -" "D 2 1 0 9 73716 3 -"])
         (hook/output-bytes ["V 2 1 2 3 4 10446 -" "D 2 1 0 9 74839 3 -"]))))

(def miniature
  "the VS leg of IMPL-PLAN §4.2's miniature (test-fixtures/build/mini): mini.core, then mini.app requiring it, then an
   edit to mini.core's stamp and the call through mini.app"
  [["eval" "(ns mini.core)"] ["eval" "(defn stamp [] :mini.core/ok)"]
   ["eval" "(ns mini.app (:require [mini.core :as core]))"] ["eval" "(defn go [] (core/stamp))"]
   ["eval" "(ns mini.core)"] ["eval" "(defn stamp [] :mini.core/edited)"]
   ["eval" "(ns mini.app)"] ["eval" "(go)"]])

(deftest miniature-action-log
  (let [labels (fn [r] (mapv (fn [x] (mapv :label x)) r))
        r1 (session (hook/open {:on true :cas-root (str root "-m") :builder-digest "b"}) miniature)
        h2 (hook/open {:on true :cas-root (str root "-m") :builder-digest "b"})
        r2 (session h2 miniature)]
    (testing "run 1: a switch back into a seen namespace plans nothing; the edit plans exactly the edited unit and its one dependent"
      (is (= [["mini.core"] ["mini.core"] ["mini.app"] ["mini.app"] [] ["mini.core" "mini.app"] [] ["mini.app"]] (labels r1)))
      (is (every? (fn [x] (every? (fn [e] (= :built (:outcome e))) x)) r1))
      (is (every? (fn [x] (every? (fn [e] (= 2 (:tier e))) x)) r1)))
    (testing "run 2, identical: the same keys, every action a tier-2 hit"
      (is (= (mapv (fn [x] (mapv :key x)) r1) (mapv (fn [x] (mapv :key x)) r2)))
      (is (= {:actions 7 :built 0 :hit 7 :diverged 0 :t1 0 :t2 7 :t3 0} (hook/summary h2))))))

(deftest engine-keys-labels-and-told-outcomes
  (testing "the executed action's key is the engine's key: bk/action-key of its key-inputs, with the hook's action fields"
    (let [h (hook/open {:on true :cas-root (str root "-k") :builder-digest "b"})
          a (first (hook/plan! h "eval" "(ns k1)"))]
      (is (= (bk/action-key (:key-inputs a)) (:key a)))
      (is (= :vs.session/eval-1 (get-in a [:key-inputs :rule])))
      (is (= {:id "valuescript-builder" :digest "b"} (get-in a [:key-inputs :tool])))
      (is (= 'k1 (:unit a)))))
  (testing "a reordered form sequence is another unit digest (the session's state is ordered)"
    (is (not= (hook/unit-digest ["a" "b"]) (hook/unit-digest ["b" "a"])))
    (is (= (hook/unit-digest ["a" "b"]) (hook/unit-digest ["a" "b"]))))
  (testing "labels: the build-gen label of the namespace in the handoff's project, else its name"
    (let [labels (hook/project-labels "/test-fixtures/build/mini")
          h (hook/open {:on true :cas-root (str root "-l") :builder-digest "b" :labels labels})]
      (is (= "//src/mini:mini.core" (get labels 'mini.core)))
      (is (= "//src/mini:mini.core" (:label (first (hook/plan! h "eval" "(ns mini.core)")))))
      (is (= "other" (:label (first (hook/plan! h "eval" "(ns other)")))))))
  (testing "a hit whose answer differs is :diverged, settled in the engine as told"
    (let [reqs [["eval" "(ns dv)"] ["eval" "(def x 1)"]]
          _ (session (hook/open {:on true :cas-root (str root "-d") :builder-digest "b"}) reqs)
          h (hook/open {:on true :cas-root (str root "-d") :builder-digest "b"})
          looked (hook/lookups h (hook/plan! h "eval" "(ns dv)"))
          lines (hook/done! h looked ["V 1 2 3 4 5 99 -" "P 1 other -"] 5)
          e (last (:log @(:engine h)))]
      (is (= :diverged (:outcome e)))
      (is (= 2 (:tier e)))
      (is (= :diverged (get-in @(:engine h) [:actions (:key e) :state])))
      (is (= 1 (count lines))))))

(deftest tier-contract
  (let [rows ["V 1 2 3 4 5 9 -" "D 1 1 0 2 77 3 -"]
        h (hook/open {:on true :cas-root (str root "-t") :builder-digest "b"})
        as (hook/plan! h "eval" "(ns tc)")
        first-run (mapv (fn [l] (read-string (subs l 4))) (hook/done! h (hook/lookups h as) rows 5))
        replay (mapv (fn [l] (read-string (subs l 4))) (hook/done! h (hook/lookups h as) rows 5))
        h2 (hook/open {:on true :cas-root (str root "-t") :builder-digest "b"})
        as2 (hook/plan! h2 "eval" "(ns tc)")
        fresh (mapv (fn [l] (read-string (subs l 4))) (hook/done! h2 (hook/lookups h2 as2) rows 5))]
    (testing "a fresh build (miss) is :built tier 2"
      (is (= [[:built 2]] (mapv (juxt :outcome :tier) first-run))))
    (testing "an in-process replay on the same hook is :hit tier 1"
      (is (= [[:hit 1]] (mapv (juxt :outcome :tier) replay))))
    (testing "a new session on the same CAS is :hit tier 2, same key"
      (is (= [[:hit 2]] (mapv (juxt :outcome :tier) fresh)))
      (is (= (mapv :key first-run) (mapv :key replay) (mapv :key fresh))))))
