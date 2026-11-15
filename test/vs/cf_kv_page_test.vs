(ns cf-kv-page-test
  "L18 r2 B1 — a KV listing's order, page cut and completeness are vs.cf.kv's (.vs), not a host wrapper's. A host answers
   the raw platform result: a KV binding its page, an object's own storage (ctx.storage.kv, no pages) its whole listing in
   whatever order the platform gives, as {\"keys\" [{\"name\" n} …]} with no \"list_complete\"."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cf.kv :as kv]))

(defn- whole [& names] {"keys" (mapv (fn [n] {"name" n}) names)})
(defn- names [page] (mapv (fn [k] (get k "name")) (get page "keys")))

(deftest object-storage-listing-is-cut-here
  (let [raw (whole "b" "d" "a" "c" "e")]
    (testing "no limit: every name, in order, complete, no cursor"
      (let [p (kv/page raw nil nil)]
        (is (= ["a" "b" "c" "d" "e"] (names p)))
        (is (true? (get p "list_complete")))
        (is (nil? (get p "cursor")))))
    (testing "a limit below the count: the first names, incomplete, the cursor the last name"
      (let [p (kv/page raw 2 nil)]
        (is (= ["a" "b"] (names p)))
        (is (false? (get p "list_complete")))
        (is (= "b" (get p "cursor")))))
    (testing "the cursor resumes after that name; walking the cursor visits every name once"
      (let [p2 (kv/page raw 2 "b")
            p3 (kv/page raw 2 (get p2 "cursor"))]
        (is (= ["c" "d"] (names p2)))
        (is (false? (get p2 "list_complete")))
        (is (= ["e"] (names p3)))
        (is (true? (get p3 "list_complete")))
        (is (nil? (get p3 "cursor")))))
    (testing "a limit equal to the count is complete"
      (let [p (kv/page raw 5 nil)]
        (is (= 5 (count (names p))))
        (is (true? (get p "list_complete")))))
    (testing "an empty listing is an empty complete page"
      (let [p (kv/page (whole) 3 nil)]
        (is (= [] (names p)))
        (is (true? (get p "list_complete")))))))

(deftest binding-page-is-used-as-it-is
  (let [raw {"keys" [{"name" "z" "metadata" {"m" 1}} {"name" "a" "metadata" nil}] "list_complete" false "cursor" "abc"}]
    (testing "a binding's page is neither re-ordered nor re-cut"
      (is (= raw (kv/page raw 1 "x"))))))
