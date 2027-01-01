;; out_writer_test.vs — *out* bound to a java.io writer: every print goes to that writer, and nothing to the program's own
;; output. (binding [*out* w] …) with a java.io.StringWriter, a PrintWriter or a BufferedWriter is how Clojure programs print to a
;; string or a file. Every expected value is Clojure 1.12.0's own answer. MEASURED before (main 5febf4addbf, 2026-12-25):
;; the text went to stdout and the writer stayed empty; with-out-str, whose writer is the runtime's own (core.vs STREAMS),
;; was right.
(ns out-writer-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn printed [f] (let [w (java.io.StringWriter.)] (binding [*out* w] (f)) (str w)))

(deftest a-string-writer-takes-every-print
  (is (= "x" (printed (fn [] (print "x")))))
  (is (= "a b\n" (printed (fn [] (println "a" "b")))))
  (is (= "\"a\" :k\n" (printed (fn [] (prn "a" :k)))))
  (is (= "\"a\"" (printed (fn [] (pr "a")))))
  (is (= "1-b" (printed (fn [] (printf "%d-%s" 1 "b")))))
  (is (= "\n" (printed (fn [] (newline)))))
  (is (= "[1 2]\n" (printed (fn [] (clojure.pprint/pprint [1 2])))))
  (is (= "" (printed (fn [] nil)))))

(deftest pieces-keep-their-order
  (is (= "a1\n:b" (printed (fn [] (print "a") (println 1) (pr :b)))))
  (is (= "012" (printed (fn [] (dotimes [i 3] (print i)))))))

(deftest the-binding-is-the-writer-itself
  (let [w (java.io.StringWriter.)]
    (is (true? (binding [*out* w] (identical? w *out*))))
    (binding [*out* w] (.write *out* "raw ") (print "p"))
    (is (= "raw p" (.toString w)))))

(deftest bindings-nest-and-end
  (let [a (java.io.StringWriter.) b (java.io.StringWriter.)]
    (binding [*out* a]
      (print "1")
      (binding [*out* b] (print "2"))
      (is (= "in" (with-out-str (print "in"))))
      (print "3"))
    (is (= ["13" "2"] [(str a) (str b)])))
  (let [w (java.io.StringWriter.)]
    (is (= :caught (try (binding [*out* w] (print "x") (throw (ex-info "e" {}))) (catch Exception _ :caught))))
    (is (= "after" (with-out-str (print "after"))))
    (is (= "x" (str w)))))

(deftest a-writer-over-a-writer
  (testing "a PrintWriter and a BufferedWriter hand it on when flushed"
    (let [w (java.io.StringWriter.) p (java.io.PrintWriter. w)]
      (binding [*out* p] (println "a") (flush))
      (is (= "a\n" (str w))))
    (let [w (java.io.StringWriter.) p (java.io.BufferedWriter. w)]
      (binding [*out* p] (print "b") (flush))
      (is (= "b" (str w))))))
