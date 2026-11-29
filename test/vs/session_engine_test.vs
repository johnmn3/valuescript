(ns session-engine-test
  "vs.toolchain.session-engine — the W2-C seam's pure contract: a build request plans one action, any other none; keys
   chain (the same requests replay the same keys, an edit changes its own key and every later one); the output bytes
   are the rows a line."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.session-engine :as engine]))

(defn- eng [] {:prev (atom "")})

(defn- keys-of [salt reqs]
  (let [e (eng)] (mapv (fn [[op x]] (mapv :key (engine/plan e salt op x))) reqs)))

(deftest plan-shapes
  (let [e (eng)]
    (is (= 1 (count (engine/plan e "s" "eval" "(def a 1)"))))
    (is (= "vs-session-eval" (:kind (first (engine/plan e "s" "eval" "(def a 1)")))))
    (is (= "vs-session-load" (:kind (first (engine/plan e "s" "load" "x.vs\n(ns x)")))))
    (is (= [] (engine/plan e "s" "stat" "")))
    (is (= [] (engine/plan e "s" "dump" "")))
    (is (= [] (engine/plan e "s" "quit" "")))
    (is (= 64 (count (:key (first (engine/plan e "s" "eval" "1"))))))))

(deftest keys-chain
  (let [reqs [["eval" "(ns m)"] ["eval" "(defn f [x] (+ x 1))"] ["eval" "(f 1)"]]
        edit [["eval" "(ns m)"] ["eval" "(defn f [x] (+ x 2))"] ["eval" "(f 1)"]]
        a (keys-of "s" reqs) b (keys-of "s" reqs) c (keys-of "s" edit) d (keys-of "t" reqs)]
    (testing "an identical session replays identical keys"
      (is (= a b)))
    (testing "an edit changes its own key and every later one, none before"
      (is (= (get a 0) (get c 0)))
      (is (not= (get a 1) (get c 1)))
      (is (not= (get a 2) (get c 2))))
    (testing "a different salt changes every key"
      (is (not= (get a 0) (get d 0))))))

(deftest output-bytes
  (is (= "V 1 a\nD 1\n" (engine/output-bytes ["V 1 a" "D 1"])))
  (is (= "" (engine/output-bytes []))))
