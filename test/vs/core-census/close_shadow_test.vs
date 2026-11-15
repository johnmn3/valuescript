;; vs-test-timeout: 300
;; gaps: CC-STREAM-03 · constraints: C3
;;
;; C3: a user namespace that requires a vs.* namespace defining its own `close!` (vs.watcher, vs.nrepl.server and
;; vs.eve-disk each do) still resolves the bare `close!` to the core row: Clojure's refer-clojure refers the core
;; name; a required namespace's vars are reached only through its alias (or an explicit :refer).
;; VSv1: `close!` is a CORE_IMPLS row (1b37d45e:src/vs/runtime.js, the stream rows after 'stream' :5995).
(ns close-shadow-test
  (:require [clojure.test :refer [deftest testing is]]
            [vs.watcher :as w]))

(deftest bare-close-is-the-core-row
  (testing "close! closes a stream although vs.watcher (required) defines its own close!"
    (let [s (stream)]
      (close! s)
      (is (true? (closed? s)))))
  (testing "the alias reaches vs.watcher's"
    (is (fn? w/close!))))
