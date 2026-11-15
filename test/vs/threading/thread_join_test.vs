;; gaps: T4 T5 · constraints: C5 C6
;;
;; `thread-future` / `thread-join` on one thread (the serial leg). VSv1 1b37d45e:src/vs/thread.js:1913-1930 (a future
;; runs its body and settles its handle) and Clojure's future contract: the handle is a VALUE (def-held, derefable,
;; joinable, `future?`), a joined throw is the body's own exception (C5: "thread-join rethrows the stored payload"),
;; and a cancelled future answers java.util.concurrent.CancellationException. The mesh halves are progs/handle_def.vs and
;; progs/join_throw.vs under run.py.
(ns thread-join-test
  "L05 C5 C6: thread-join on one thread."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :as th]))

(def f (th/thread-future (fn [] 42)))

(deftest handle-is-a-value
  (testing "a def-held future joins and derefs to its value (C6)"
    (is (future? f))
    (is (= 42 (th/thread-join f)))
    (is (= 42 @f))
    (is (= 42 (th/thread-join f)) "a second join answers the same value"))
  (testing "the 2- and 3-arity legs apply f to their arguments"
    (is (= 6 (th/thread-join (th/thread-future inc 5))))
    (is (= 5 (th/thread-join (th/thread-future + 2 3))))))

(deftest join-rethrows-the-body-exception
  (testing "a thrown body rethrows its own exception at the joiner (C5)"
    (is (= "boom" (try (th/thread-join (th/thread-future (fn [] (throw (ex-info "boom" {:k 1})))))
                       (catch Exception e (ex-message e)))))
    (is (= {:k 1} (try (th/thread-join (th/thread-future (fn [] (throw (ex-info "boom" {:k 1})))))
                       (catch Exception e (ex-data e)))))))

(deftest join-of-a-non-future
  (testing "thread-join answers anything that is not a future as it is"
    (is (= 5 (th/thread-join 5)))
    (is (nil? (th/thread-join nil)))))
