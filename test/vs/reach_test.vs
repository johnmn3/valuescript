(ns reach-test
  "What a session that loads a file is given of the files before it (vs.main.plan reach, lacking): the definitions the file
   names, said and not run; a macro it names, run with all its code reaches and with the statements that fill what it reads;
   everything, where a macro looks names up as it runs. And what is asked for again when a compile's code names a definition
   it was not told of."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.plan :as plan]))

(defn d
  "a definition's lines in a file's kept part: kind+flags, its name, the entry it stands under, what it was built against, what
   its code names, the classes it may name"
  ([flags nm] (d flags nm nm [] [] []))
  ([flags nm deps code] (d flags nm nm deps code []))
  ([flags nm entry deps code classes]
   (str "N\t" flags "\tdig\tsha\t" entry "\t" nm "\n"
        (str/join (map (fn [x] (str "D " x "\n")) deps))
        (when (seq code) (str "L " (str/join "\t" code) "\n"))
        (when (seq classes) (str "C " (str/join "\t" classes) "\n")))))

(def part-a
  (str "\n"
       (d "f" "a/plain" [] ["a/helper"])
       (d "f" "a/helper")
       (d "fv" "a/rest-fn")
       (d "vrh" "a/table")
       (d "f" "a/put!" ["cohost.core/swap!"] ["a/table" "cohost.core/swap!"])
       (d "-rh" "a/__form5" [] ["a/put!"])
       (d "-rh" "a/__form6" [] ["a/helper"])
       (d "f" "a/lookup" [] ["a/table" "clo-1"])
       (d "fm" "a/mac" ["a/other-mac"] ["a/lookup"])
       (d "fm" "a/other-mac" [] ["resolve"])
       (d "fm" "a/asks" [] ["a/asker"])
       (d "f" "a/asker" [] ["resolve"])
       (d "-rh" "a/__form9" "a/plain" [] ["a/plain"] [])
       (d "-rhs" "k.Box/__form0" "k.Box/__form0" [] ["vs.interop/register-class!"] ["k.Box" "k.Lid"])
       (d "-rhs" "k.Lid/__form0" "k.Lid/__form0" [] ["vs.interop/register-class!"] ["k.Lid"])
       (d "f" "a/boxes" "a/boxes" [] [] ["k.Box"])
       (d "fm" "a/box-mac" [] ["a/boxes"])
       "K clo-1\ta/in-clo\n"
       (d "f" "a/in-clo")))

(def ix (plan/index [["" (str "\n" (d "f" "vs.interop/register-class!"))] ["a.clj" part-a]]))
(defn reach [used] (plan/reach ix used [] [] (fn [_] false)))

(deftest a-name-only-named-is-a-fact
  (let [r (reach ["a/plain" "a/rest-fn"])]
    (is (= #{} (:run r)))
    (is (= #{"a/plain" "a/rest-fn"} (:fact r)))
    (is (= #{} (:clo r))))
  (testing "with the closures its code makes, and not what those call"
    (is (= {:run #{} :fact #{"a/lookup"} :clo #{"clo-1"}} (reach ["a/lookup"])))))

(deftest a-macro-is-run-with-what-it-reaches
  (let [r (reach ["a/mac"])]
    (is (= #{"clo-1"} (:clo r)))
    (testing "what its code calls, through a closure too"
      (is (contains? (:run r) "a/lookup"))
      (is (contains? (:run r) "a/in-clo")))
    (testing "the statement that fills the table it reads, and what that calls; no other statement"
      (is (contains? (:run r) "a/__form5"))
      (is (contains? (:run r) "a/put!"))
      (is (not (contains? (:run r) "a/__form6"))))
    (is (not (contains? (:run r) "a/plain")))))

(deftest a-class-comes-with-what-says-it
  (testing "a statement that says a class whole is asked for by that class alone"
    (is (contains? (:run (reach ["a/box-mac"])) "k.Box/__form0")))
  (is (not (contains? (:run (reach ["a/mac"])) "k.Box/__form0")))
  (testing "a class values have from the start comes with any macro"
    (let [run (:run (plan/reach ix ["a/mac"] [] ["k.Lid"] (fn [_] false)))]
      (is (contains? run "k.Lid/__form0"))
      (testing "and not one that only names it"
        (is (not (contains? run "k.Box/__form0")))))))

(deftest a-macro-that-looks-names-up-is-given-everything
  (is (= (plan/everything ix) (reach ["a/asks"])))
  (testing "not one whose records were only built against such a macro: its own compile ran that"
    (is (not (contains? (:run (reach ["a/mac"])) "a/asks")))))

(deftest a-definition-not-told-of-is-asked-for
  (let [none {:run #{} :fact #{}} st (fn [i] (= i 1))]
    (is (= ["a/rest-fn"] (plan/lacking ix none st ["a/plain" "a/rest-fn" "b/unknown"])))
    (is (= ["a/mac"] (plan/lacking ix none st ["a/mac"])))
    (is (= [] (plan/lacking ix (reach ["a/rest-fn"]) st ["a/plain" "a/rest-fn"])))))

(deftest the-names-a-text-may-mean
  (is (= #{"a/plain" "a/rest-fn"}
         (set (plan/names-in ix "(ns b (:require [a :as x]))\n(defn f [] (x/plain 1) (x/rest-fn))"))))
  (is (= [] (plan/names-in ix "(ns b)\n(defn f [] (plain 1))"))))
