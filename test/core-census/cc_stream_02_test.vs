;; CC-STREAM-02 — `stream?` predicates both stream shapes.
;;
;; Severity: missing (gap doc §12-A).
;; Steps: (stream? (stream)) → true; (stream? 42) → false; (stream? nil) → false.
;; Expected (VSv1): stream? accepts the SAB-backed Ref and the stackless JS-object
;;   fallback (1b37d45e:src/vs/runtime.js:6017).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `stream?`
;;   (`X 2 0 2689 Unable to resolve symbol: stream? in this context`).
(ns cc-stream-02-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest stream?-predicates-both-shapes
  (testing "a fresh stream is a stream"
    (is (stream? (stream))))
  (testing "non-streams are not streams"
    (is (not (stream? 42)))
    (is (not (stream? nil)))
    (is (not (stream? {})))
    (is (not (stream? [])))))
