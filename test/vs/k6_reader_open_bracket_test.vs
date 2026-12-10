(ns k6-reader-open-bracket-test
  (:require [clojure.test :refer [deftest is testing]]))
;; vs-test-timeout: 1200 — a compile on THE DEFAULT CORE walls at the default 60 s (MEASURED 2026-12-05 9:05 PM ET:
;; WALLED(compile rc 124: timeout 60s)): the front reads every surface source for its own names first

;; K6: an open bracket ends a token, as Clojure's reader ends it. MEASURED before (2026-12-05, usermanager on the default
;; core): instaparse.core/parse's `[parser text &{:as options}]` read `&{:as` as one symbol and the session failed the
;; prelude with "Unmatched delimiter: }" — src/vs/reader.vs vs-token-end?.

(defn- kw-rest [x &{:keys [a b] :or {b 0}}] [x a b])
(defn- vec-rest [x &[y z]] [x y z])
(defn- call-abut [] (vector(inc 1)[2]{:k 3}))

(deftest open-bracket-ends-a-token
  (testing "& abutting a map or vector destructure"
    (is (= [1 2 0] (kw-rest 1 :a 2)))
    (is (= [1 2 3] (kw-rest 1 :b 3 :a 2)))
    (is (= [1 2 3] (vec-rest 1 2 3))))
  (testing "a symbol abutting ( [ {"
    (is (= [2 [2] {:k 3}] (call-abut))))
  (testing "a run-time read agrees"
    (is (= '[a & {:as o}] (read-string "[a &{:as o}]")))))
