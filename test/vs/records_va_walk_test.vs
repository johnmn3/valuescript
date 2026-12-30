;; THE WALK'S REST ARMS (vs.toolchain.records va-late-definer): a rest arm `\x01va<ns>/<name>` that no K row covers is
;; a late body only of a request other than its own. In its own request it stays with its form's records, the metadata
;; its def wrote among them: a defmacro's `:macro`. Cut from them, every macro `(defcore)` writes in eve.host lost its
;; `:macro` in the records, and a program on eve's served stream compiled `(double x)` as a call (`RUN-TRIP form …
;; eve.host/double`, host smoke's fetch_on_miss, 2026-12-21).
(ns records-va-walk-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.records :as records]))

(def va-double (str (char 1) "vaeve.host/double"))

(deftest a-rest-arm-in-its-own-request-stays-with-its-form
  (testing "the V row of the arm's own request names no late definer"
    (is (nil? (records/va-late-definer {"vaeve.host/double" 5} va-double 5)))))

(deftest a-rest-arm-emitted-later-is-its-definer's-late-body
  (testing "the V row of an earlier request is the definer"
    (is (= 3 (records/va-late-definer {"vaeve.host/double" 3} va-double 5)))))

(deftest a-rest-arm-no-v-row-names
  (testing "no V row of the arm: no definer"
    (is (nil? (records/va-late-definer {"vaeve.host/long" 3} va-double 5)))))

;; A LATE BODY OF ANOTHER FILE (vs.toolchain.records other-file-definer): p.clj, request 1, defines (defprotocol W (uw
;; [t])); u.clj, request 2, calls p/uw. The session writes uw's body while u.clj compiles, and no V row names it.
(def nssrc {"q.p" #{"p.clj"} "q.u" #{"u.clj"}})
(def src-of {1 "p.clj" 2 "u.clj" 3 "p2.clj"})

(deftest a-method-body-emitted-in-another-file-is-its-protocol's
  (is (= 1 (records/other-file-definer nssrc {"q.p/uw" 1} src-of "q.p/uw" 2))))

(deftest a-body-of-the-file's-own-namespace-stays
  (testing "in its own file, and in a file that also defines in the namespace"
    (is (nil? (records/other-file-definer nssrc {"q.p/uw" 1} src-of "q.p/uw" 1)))
    (is (nil? (records/other-file-definer {"q.p" #{"p.clj" "p2.clj"}} {"q.p/uw" 1} src-of "q.p/uw" 3)))))

(deftest a-body-no-defining-file-names-stays
  (is (nil? (records/other-file-definer nssrc {"q.p/uw" 2} src-of "q.p/uw" 2)))
  (is (nil? (records/other-file-definer nssrc {} src-of "q.p/uw" 2)))
  (is (nil? (records/other-file-definer {} {"q.p/uw" 1} src-of "q.p/uw" 2))))

(deftest a-namespace-s-name-is-not-its-metadata
  (is (= "a.b" (records/ns-of "(ns a.b)")))
  (is (= "a.b" (records/ns-of ";; c\n(ns ^:no-doc a.b\n  \"doc\")")))
  (is (= "a.b" (records/ns-of "(ns ^{:author \"x } y\" :k {:z 1}} ^:no-doc a.b (:require c))")))
  (is (nil? (records/ns-of "(def x 1)"))))

;; THE UNITS OF ONE REQUEST (vs.toolchain.records request-units): [first-record form name seq]. Request 68 of eve's
;; map.cljc is a `(do …)`: a defn (its metadata without a name, its fn), the statement that stores its var, a declare
(deftest a-request-s-statements-each-have-their-own-number
  (is (= {10 [68 0] 11 [1000068 1] 13 [nil 2] 14 [2000068 3]}
         (records/request-units 68 [[10 4 nil 0] [13 4 "m/f" 1] [11 5 nil 0] [14 6 nil 0]]))))

(deftest a-late-body-and-a-closure-keep-their-order
  (is (= {10 [68 0] 11 [nil 1000000] 12 [nil 0] 13 [nil 1]}
         (records/request-units 68 [[10 4 nil 0] [11 5 "m/late" 1000000] [12 5 "clo-1" 0] [13 6 "m/f" 0]]))))

(deftest a-request-of-one-form-is-as-it-was
  (is (= {10 [7 0] 11 [nil 1]} (records/request-units 7 [[10 4 nil 0] [11 4 "m/f" 1]])))
  (is (= {10 [nil 0]} (records/request-units nil [[10 4 nil 0]]))))

;; A LATE DEFINITION'S OWN RECORDS (vs.toolchain.records follows-late?): (declare x) before x's defn leaves x's value
;; record, a late body of the defn's request, then the record of its metadata, which names x first
(deftest a-late-declare-keeps-its-metadata
  (is (true? (boolean (records/follows-late? "m/x" true {:name "" :leaves [[8 "m/x"] [16 "vs.core/rt-var-of-fn"]]}))))
  (is (true? (boolean (records/follows-late? "m/x" true {:name "clo-0123456789abcdef" :leaves []}))))
  (is (true? (boolean (records/follows-late? "m/x" false {:name "" :leaves [[8 "m/y"]]})))))

(deftest the-next-form-does-not-follow-a-late-body
  (is (false? (boolean (records/follows-late? "q.p/uw" true {:name "" :leaves [[8 "q.p/Preparable"] [16 "q.p/uw"]]}))))
  (is (false? (boolean (records/follows-late? "q.p/uw" true {:name "" :leaves []})))))

;; A LIFTED HELPER NAMES NO STATEMENT (vs.toolchain.records lifted-cap?): a cap with no certificate came with a statement
(deftest a-lifted-helper-names-no-statement
  (is (true? (boolean (records/lifted-cap? "m/reduce__zhcap" {}))))
  (is (true? (boolean (records/lifted-cap? "m/zhcap_c_reduce" {}))))
  (is (false? (boolean (records/lifted-cap? "m/reduce__zhcap" {"m/reduce__zhcap" ["cost v1 resources=blocks"]}))))
  (is (false? (boolean (records/lifted-cap? "m/reduce" {}))))
  (is (false? (boolean (records/lifted-cap? nil {})))))
