;; CC-STREAM-06 — `>!!` on a closed stream throws; `<!!` on closed/empty returns nil.
;;
;; Severity: missing (gap doc §12-A).
;; Steps: (def s (stream)); (close! s); (>!! s 1) → throws; (<!! s) → nil.
;; Expected (VSv1): >!! throws `>!!: stream closed`; <!! returns nil
;;   (1b37d45e:src/vs/runtime.js:6103, :6120).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `>!!`, `<!!`, `close!`, `stream`.
(ns cc-stream-06-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(deftest closed-stream-put-throws
  (testing ">!! on a closed stream throws"
    (let [s (stream)]
      (close! s)
      (let [e (caught (fn [] (>!! s 1)))]
        (is (not= :returned e) "it threw")
        (is (re-find #"closed" (str (ex-message e)))
            "the message names the closed stream")))))

(deftest closed-stream-take-is-nil
  (testing "<!! on a closed, empty stream returns nil"
    (let [s (stream)]
      (close! s)
      (is (nil? (<!! s)))))
  (testing "<!! on an open, empty stream with no writer does not return a value here — see CC-STREAM-04"
    (is true)))
