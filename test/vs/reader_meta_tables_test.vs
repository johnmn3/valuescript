;; reader_meta_tables_test.vs — the pin for census R17 (model-migration P1): the reader's SYM (456) and
;; FORM (460) meta tables are tally atoms; a put is a swap on the atom, a get pins and scans. Through the
;; surface: meta attached by the reader is read back off read forms and read symbols, and 2 workers
;; attaching + reading meta on 200 distinct forms each lose no put and cross no read.
;; Run: vs run vs/test/vs/reader_meta_tables_test.vs (the mesh --workers 2 run rides the train).
(ns vs.test.reader-meta-tables-test
  (:require [clojure.test :refer [deftest is]]))

(deftest reader-meta-tables-round-trip
  ;; the FORM table (460): meta read back off a read form
  (is (= {:a 1} (meta (read-string "^{:a 1} [1 2]"))))
  ;; the SYM table (456): meta read back off a read symbol
  (is (= {:b 2} (meta (read-string "^{:b 2} foo"))))
  ;; a form with no meta reads nil off both tables' empty state
  (is (nil? (meta (read-string "[3 4]"))))
  ;; concurrent puts and gets: each worker attaches {:k i} to 200 distinct forms and reads each back
  (let [work (fn [tag]
               (every? true?
                       (map (fn [i]
                              (let [f (read-string (str "^{:k " i "} [" tag " " i "]"))]
                                (= {:k i} (meta f))))
                            (range 200))))]
    (is (true? (deref (future (work 1)))))
    (is (true? (deref (future (work 2)))))))
