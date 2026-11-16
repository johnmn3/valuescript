;; agg-validate.vs — post-harvest validation probe (L-AGG): compiled by the
;; RESIDENT SESSION on the harvested tree, so the analyzer that walks these
;; forms is the one whose records were just minted from the edited
;; analyzer.vs / macros.vs. Expectations:
;;   - VS_F5_TRACE (set in the environment by mint-on-j.sh) prints one
;;     "VS_F5_TRACE validate/add-row tier 1" line when fold-chunk's unit
;;     compiles (tier 1: the base has no long binding edge at the site).
;;   - every chk below passes (a failure throws ex-info -> an E row).
;;   - the with-redefs row proves the C-9 capture check runs the ORIGINAL
;;     form under a redefined step root.
(ns validate
  (:require [clojure.string :as str]))

(defn chk [label want got]
  (if (= want got) true (throw (ex-info (str "CHK FAIL " label) {:want want :got got}))))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn row-of [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-long (subs line (+ i 1)))]))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map row-of lines))))

(def sample ["oslo;5" "oslo;9" "oslo;-2" "bergen;3" "bergen;7" "troms;0"])

(defn run-checks []
  (chk "p1-answer" {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]}
       (fold-chunk sample))
  (chk "c9-with-redefs" {"oslo" [1 1 1 1]}
       (with-redefs [add-row (fn [acc [name t]] (assoc! acc name [1 1 1 1]))]
         (fold-chunk ["oslo;5"])))
  (chk "after-redefs" {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]}
       (fold-chunk sample))
  :all-pass)

(run-checks)
