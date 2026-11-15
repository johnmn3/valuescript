;; gaps: ASYNC-04 · constraints: C11 C12
;;
;; VSv1: 1b37d45e:src/vs/runtime.js :6040-6140 (rendezvous streams: stream, stream?, >!!, <!!, offer!, poll!, close!,
;; closed?). Unbuffered: a put hands its value directly to a taker; `offer!` never parks (true only when a taker is
;; parked, else false, false on a closed stream); `poll!` takes a parked putter's value or answers nil; `close!`
;; seals the stream (a later `>!!` throws "stream closed"; `<!!` of a closed, drained stream answers nil).
;; One thread cannot be both partner: a rendezvous with nobody on the other side throws a named error instead of
;; hanging. The cross-thread rendezvous is vs/wasm-threads/tests/progs/rendezvous.vs.
(ns streams-test
  "L13 C11, C12: one implementation of the eight stream names."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest stream-names-resolve
  (testing "C11: all eight names are functions"
    (is (every? fn? [stream stream? >!! <!! offer! poll! close! closed?]))))

(deftest stream-lifecycle
  (testing "C11: construct, predicate, close"
    (is (= [true false true]
           (let [s (stream)] [(stream? s) (closed? s) (do (close! s) (closed? s))])))
    (is (false? (stream? 42)))
    (is (false? (stream? nil)))
    (is (true? (closed? (close! (stream)))) "close! answers the stream")))

(deftest offer-poll-empty
  (testing "C11: offer! with no taker is false; poll! with no putter is nil; neither parks"
    (let [s (stream)]
      (is (false? (offer! s 1)))
      (is (nil? (poll! s))))
    (let [s (close! (stream))]
      (is (false? (offer! s 1)) "closed: false"))))

(deftest closed-stream-take
  (testing "C11: <!! of a closed, drained stream is nil; >!! on a closed stream throws"
    (let [s (close! (stream))]
      (is (nil? (<!! s)))
      (is (thrown-with-msg? IllegalStateException #"stream closed" (>!! s 1))))))

(deftest rendezvous-with-no-partner
  (testing "C12: on one thread a put with no taker, or a take with no putter, throws a named error"
    (is (thrown-with-msg? IllegalStateException #"no taker" (>!! (stream) 1)))
    (is (thrown-with-msg? IllegalStateException #"no putter" (<!! (stream))))))

(deftest not-a-stream
  (testing "C11: a non-stream argument is refused"
    (is (thrown? Exception (>!! 42 1)))
    (is (thrown? Exception (<!! 42)))))
