(ns auto-kw-invoke-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; A KEYWORD HEAD IS RESOLVED AS ITS LITERAL IS (analyzer.vs, the reader-keyword? head arm). UP1 finish unit 4 resolves
;; an auto-resolved keyword against the namespace where a keyword is a literal (resolve-auto-kw): `::k` is :<ns>/k and
;; `::alias/k` :<the alias's target>/k, as Clojure's reader gives them. A keyword called as a function, (::k m), is
;; lowered to (get m <the head>), and its head must be the same keyword the literal `{::k …}` keys with. MEASURED before
;; (the six-the bake): (::k {::k 1}) answered nil — the lookup used the reader's unresolved keyword — so
;; vs.http.router's (::compiled (meta handler)) found nothing and test/broker/http_router_test's reverse route over a
;; handler answered nil.

(deftest a-keyword-head-resolves-as-its-literal-does
  (let [m {::k 1 :clojure.string/s 2}]
    (is (= 1 (::k m)) "::k as the head finds the key {::k …} wrote")
    (is (= 1 (:auto-kw-invoke-test/k m)) "the same key, spelled out")
    (is (= 2 (::str/s m)) "an alias's ::alias/k")
    (is (= :none (::missing m :none)) "the default arity")
    (is (= 1 (-> m ::k)) "threaded into the head position")))
