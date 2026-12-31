;; vs-test-timeout: 600
;; A program with the REPL in it (^:vs/repl) and libraries it did not compile itself — vs.reader, which the artifact carries,
;; and eve.process, which THE SERVED STREAM does (toolchain/eve-closure.txt): eval sees the program's own copy. MEASURED before
;; (2026-12-30, src/hosts/cohost-boot's program): the REPL was told of the libraries compiled in this compile alone, and
;; `(require 'vs.reader)` answered "Could not locate vs/reader.vs on the classpath".
(ns ^{:vs/repl true} repl-served-lib-test
  (:require [clojure.test :refer [deftest is]]
            [eve.process :as proc]
            [vs.reader :as rdr]))

(defn- ev [form] (try (eval form) (catch :default e [:threw (ex-message e)])))

(deftest a-carried-namespace-is-the-program-s
  (let [was @rdr/rc-dialect]
    (try
      (reset! rdr/rc-dialect "of the program")
      (is (= "of the program" (ev '(do (require 'vs.reader) @vs.reader/rc-dialect))))
      (finally (reset! rdr/rc-dialect was)))))

(deftest a-served-library-is-the-program-s
  (is (= (proc/thread-id) (ev '(do (require 'eve.process) (eve.process/thread-id))))))

;; the core the program is compiled on is a served library as well, but its names stay the REPL's own: a program carries
;; only the rows it calls
(deftest a-core-function-the-program-never-calls-answers-in-the-repl
  (is (= [[1 2] [3]] (ev '(partitionv-all 2 [1 2 3]))))
  (is (= {:a 2} (ev '(update-vals {:a 1} inc)))))
