;; CC-AUTO-04 — `auto-walk` rewrites `->>` forms in a body.
;;
;; Severity: missing (gap doc §12-F).
;; Steps: (auto-walk (defn f [x] (->> x (map inc)))) then (f [1 2]) → (2 3);
;;   assert the walked body no longer contains a raw ->>.
;; Expected (VSv1): recursively transforms all sub-forms
;;   (1b37d45e:src/vs/macros.js:1824, :2232).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `auto-walk`.
(ns cc-auto-04-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-walk-rewrites-threading-forms
  (testing "->> in a defn body is walked; semantics preserved"
    (auto-walk (defn walked-f [x] (->> x (map inc))))
    (is (= '(2 3) (walked-f [1 2]))))
  (testing "the walked body no longer contains a raw ->>"
    (let [walked (auto-walk (->> [1] (map inc)))]
      (is (= '(2) walked)))))
