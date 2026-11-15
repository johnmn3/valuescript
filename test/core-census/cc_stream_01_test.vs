;; CC-STREAM-01 — `stream` constructs a rendezvous stream.
;;
;; Severity: missing (gap doc §12-A; 0f37cf564:GAP-CORE-CENSUS.md §A).
;; Steps: (def s (stream)) — assert (stream? s) is true.
;; Expected (VSv1): (stream) returns a stream value (1b37d45e:src/vs/runtime.js:5995).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED —
;;   `X 2 0 2689 Unable to resolve symbol: stream in this context`; no wasm emitted.
;; When `stream` lands, this file compiles and the deftests below run as the conformance suite.
(ns cc-stream-01-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest stream-constructs-a-rendezvous-stream
  (testing "(stream) builds a stream value"
    (let [s (stream)]
      (is (stream? s)))))
