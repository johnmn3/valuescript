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
  (testing "rows a line, the clock's fields out"
    (is (= "V 7 2803 342 3181 2305 _ -\nP 7 2803 2305 2305 2305 2305 -\nD 7 1 0 2305 _ 3182 -\n"
           (engine/output-bytes ["V 7 2803 342 3181 2305 5188 -" "T 7 2803 762 35 4400 2305 -"
                                 "P 7 2803 2305 2305 2305 2305 -" "D 7 1 0 2305 5325 3182 -"])))
    (is (= (engine/output-bytes ["V 2 1 2 3 4 10425 -" "D 2 1 0 9 73716 3 -"])
           (engine/output-bytes ["V 2 1 2 3 4 10446 -" "D 2 1 0 9 74839 3 -"])))
    (is (= "" (engine/output-bytes [])))))
