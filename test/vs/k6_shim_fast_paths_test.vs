;; k6_shim_fast_paths_test.vs — the default core's hot checks give the answers their slow forms gave. Three of cohost's
;; shim's steps were taken at every call of a core fn: the class behind an `instance?` or a cast found by name in a map,
;; a host object told from the host's own data by a map lookup on the value, and checked arithmetic for each digit of
;; parse-long. MEASURED before (2026-12-24, pair 7f39dc69ba6be0c3, `vs run`, default core): (conj! t x) 3,864 ns, (deref a)
;; 5,490, (parse-long "125") 14,445; on VS's own core 2,297, 195 and 80.
(ns k6-shim-fast-paths-test
  (:require [clojure.test :refer [deftest is testing]]
            [cohost.shim :as shim]))

(defrecord Rec [a])
(deftype Typ [a] clojure.lang.IDeref (deref [_] a) clojure.lang.Counted (count [_] 7))
(defprotocol P (p [x]))

(def values
  [nil 1 2.5 1N "s" :k 'sym \c true [1] '(1) {:a 1} #{1} (range 3) (atom 1) (ex-info "m" {}) (->Rec 1) (Typ. 1)
   (reify clojure.lang.IDeref (deref [_] 9)) (transient []) inc #'inc (sorted-map 1 2)
   {:vs-type "not/a-class"} {:vs-type 5}])

(def classes
  '[clojure.lang.ISeq clojure.lang.IPersistentMap clojure.lang.IPersistentVector clojure.lang.IDeref clojure.lang.Counted
    clojure.lang.ITransientCollection clojure.lang.IEditableCollection clojure.lang.Ratio clojure.lang.IObj
    clojure.lang.IExceptionInfo java.lang.String java.lang.Character java.lang.Number java.util.Map java.lang.Object
    clojure.lang.Named clojure.lang.IFn])

(deftest a-class-looked-up-once-answers-as-one-looked-up-each-time
  (doseq [c classes :let [is? (shim/instance-fn c) cast (shim/cast-fn c)] v values]
    (is (= (shim/instance-of? c v) (is? v)) (str c " " (pr-str (class v))))
    (is (= (try (do (shim/check-cast c v) :ok) (catch ClassCastException e (ex-message e)))
           (try (do (cast v) :ok) (catch ClassCastException e (ex-message e))))
        (str "cast " c))))

(deftest a-host-object-is-told-from-host-data
  (is (= 1 @(->Typ 1)))
  (is (= 9 @(reify clojure.lang.IDeref (deref [_] 9))))
  (is (= 7 (count (->Typ 1))))
  (is (= {:a 1 :b 2} (into {} (assoc (->Rec 1) :b 2))))
  (is (= "x/y" (:vs-type (assoc {:vs-type "x/y"} :n 1))) "a map with that key is a map")
  (is (= [1 2] (persistent! (conj! (transient [1]) 2))))
  (is (= {1 2} (persistent! (assoc! (transient {}) 1 2))))
  (is (thrown? ClassCastException (conj! [1] 2))))

(deftest parse-long-to-the-edges
  (is (= [0 125 -125 125 7] (mapv parse-long ["0" "125" "-125" "+125" "007"])))
  (is (= [999999999999999999 -999999999999999999] (mapv parse-long ["999999999999999999" "-999999999999999999"])) "18 digits")
  (is (= [Long/MAX_VALUE Long/MIN_VALUE] (mapv parse-long ["9223372036854775807" "-9223372036854775808"])) "19 digits")
  (is (= [nil nil nil nil nil nil nil] (mapv parse-long ["9223372036854775808" "-9223372036854775809" "" "-" "1a" " 1" "1.0"])))
  (is (= [2147483647 -2147483648] [(Integer/parseInt "2147483647") (Integer/parseInt "-2147483648")]))
  (is (thrown? NumberFormatException (Integer/parseInt "2147483648")))
  (is (thrown? NumberFormatException (Long/parseLong "12x")))
  (is (= [255 -5] [(Long/parseLong "ff" 16) (Integer/parseInt "-101" 2)])))
