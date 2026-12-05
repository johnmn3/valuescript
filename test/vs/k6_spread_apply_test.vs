(ns k6-spread-apply-test
  (:require [clojure.test :refer [deftest is testing]]))

;; K6 (docs/cohost-in-vs/K6-HANDOFF.md, open defects 1 and 2), on THE DEFAULT CORE (every bare core name here is
;; cohost.core's, a program fn served from the family's records):
;; 1. THE LINK's spread (a call of nine args or more, "S &N") never asked a split defn's rest arm, so a program
;;    multi-arity variadic called that wide threw its site's name — MEASURED on a front compiled on the default core:
;;    `RUN-TRIP form 5949 cohost.core/str &9`. boot.vs $lk_dspread (1b) / $lk_spshape kind 3.
;; 2. `apply` (and a call through a value) of four to eight args reached program_runtime.vs $calln, which packed the
;;    args only when $clo_core said the fn was no core fn value — and $clo_core read every capture-free closure whose
;;    cid is a name leaf as one, a program defn's value by name (cohost.core/min, a program's own variadic) included, so
;;    the call fell to the arity throw: `(apply min [5 4 3 1 2])` -> "Wrong number of args (5) passed to a fn".

(defn- mv ([x] x) ([x y] [x y]) ([x y & more] (count more)))
(defn- only-rest [& xs] (count xs))
;; 3. a spread of a VALUE def (a def whose value is a fn: cohost.core's `(def str clojure.core/str)`) had no program defn at
;;    arity N and no rest arm, so THE LINK threw the site's name — MEASURED: gen3 (the front compiled by a front on the
;;    default core) `RUN-TRIP form 5948 cohost.core/str &9`. boot.vs $lk_dspread (1c): the Var route.
(def vmin min)
(def vmv mv)

(deftest spread-reaches-a-split-rest-arm
  (testing "a direct call of nine and twelve args reaches the rest arm (defect 1)"
    (is (= 7 (mv 1 2 3 4 5 6 7 8 9)))
    (is (= 10 (mv 1 2 3 4 5 6 7 8 9 10 11 12)))
    (is (= 9 (only-rest 1 2 3 4 5 6 7 8 9)))
    (is (= "123456789" (str 1 2 3 4 5 6 7 8 9)))
    (is (= 1 (min 9 8 7 6 5 4 3 1 2))))
  (testing "a direct call of nine args or more of a value def (defect 3)"
    (is (= 1 (vmin 9 8 7 6 5 4 3 1 2)))
    (is (= 7 (vmv 1 2 3 4 5 6 7 8 9)))
    (is (= "abcdefghij" (str "a" "b" "c" "d" "e" "f" "g" "h" "i" "j")))))

(deftest apply-past-three-args
  (testing "apply of a core variadic past three args (defect 2)"
    (is (= 1 (apply min [3 1 2])))
    (is (= 1 (apply min [4 3 1 2])))
    (is (= 1 (apply min [5 4 3 1 2])))
    (is (= 1 (apply min [9 8 7 6 5 4 3 1 2])))
    (is (= 9 (apply max [1 2 3 4 5 6 7 8 9])))
    (is (= "012345678910111213141516171819" (apply str (range 20))))
    (is (= 20 (count (apply vector (range 20))))))
  (testing "apply of a program's split variadic past three args"
    (is (= 1 (apply mv [1 2 3])))
    (is (= 2 (apply mv [1 2 3 4])))
    (is (= 3 (apply mv [1 2 3 4 5])))
    (is (= 7 (apply mv [1 2 3 4 5 6 7 8 9])))
    (is (= 9 (apply only-rest [1 2 3 4 5 6 7 8 9]))))
  (testing "a call through a value of five args"
    (is (= 3 (let [f mv] (f 1 2 3 4 5))))
    (is (= 1 (let [f min] (f 5 4 3 1 2))))))
