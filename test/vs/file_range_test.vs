;; work: W7 (Landing E) · constraint: the file-range / deferred-text acceptance rows
;; (W7 DESIGN §9). Row 14 of the design's table (VS_F6_FWD=why prints) is an env row
;; run by the gate script, not a row of this file — it is named in GATE-RESULTS.
;; vs-test-timeout: 900 — measured (Landing E): the java.io.File interop forms
;; compile at ~10-30x the plain-form cost in the analyzer session (the rm defn
;; alone is ~38 s of the default 60 s bound); the file's forms sum past it.
;; The bound is compile time only; the rows themselves run in seconds.
(ns file-range-test
  "W7: slurp answers a deferred text for a regular file; split-lines over it is a
  file-range; folds over the range run the fold engine's stamped slice brackets and
  answer exactly the serial fold; a changed file throws file-range/stamp-mismatch."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(defn- tp [nm] (str "file_range_" nm ".txt"))
(defn- rm [p] (.delete (java.io.File. p)))
(defn- materialised [p] (str (slurp p)))
(defn- serial-fold [p]
  (reduce + 0 (map (fn [l] (count l)) (str/split-lines (materialised p)))))
(defn- range-fold
  ([p] (range-fold p nil))
  ([p w]
   ;; the file-range of p, through core's deferred entry (DEFER: a program's own slurp answers a string)
   (let [lines (str/split-lines (vs.core/prog--slurp--1 p))]
     (if (nil? w)
       (fold + (fn [acc l] (+ acc (count l))) lines)
       (fold w + (fn [acc l] (+ acc (count l))) lines)))))
(defn- fold-over [r]
  (fold + (fn [acc l] (+ acc (count l))) r))
(defn- named-throw [thunk]
  (try (thunk) :no-throw
       (catch :default e (:name (ex-data e)))))

(deftest w7-1-small-file
  (let [p (tp "small")]
    (spit p "alpha\nbeta\ngamma\n")
    ;; the mechanism, asked of core's deferred entry
    (is (true? (vs.core/deferred-text? (vs.core/prog--slurp--1 p))))
    (is (false? (string? (vs.core/prog--slurp--1 p))))
    (is (true? (vs.core/file-range? (str/split-lines (vs.core/prog--slurp--1 p)))))
    ;; the language: a program's slurp answers a string, its split-lines a vector
    (is (true? (string? (slurp p))))
    (is (= "alpha\nbeta\ngamma\n" (slurp p)))
    (is (true? (vector? (str/split-lines (slurp p)))))
    (is (= ["alpha" "beta" "gamma"] (vec (str/split-lines (slurp p)))))
    (is (= (serial-fold p) (range-fold p)))
    (rm p)))

(deftest w7-2-crlf-file
  (let [p (tp "crlf")]
    (spit p "a\r\nbb\r\nccc\r\n")
    (is (= (serial-fold p) (range-fold p)))
    (is (= (serial-fold p) (range-fold p 2)))
    (rm p)))

(deftest w7-3-empty-file
  (let [p (tp "empty")]
    (spit p "")
    (is (= 1 (count (str/split-lines (slurp p)))))
    (is (= 0 (range-fold p)))
    (is (= (serial-fold p) (range-fold p)))
    (rm p)))

(deftest w7-4-long-line-crossing
  (let [p (tp "longline")
        big (apply str (repeat 70000 "x"))]
    (spit p (str big "\nshort\n"))
    (is (= (serial-fold p) (range-fold p)))
    (is (= (serial-fold p) (range-fold p 4)))
    (rm p)))

(deftest w7-5-multi-megabyte
  (let [p (tp "big")
        line "1234567890123456789012345678901234567890123456789\n"
        content (apply str (repeat 50000 line))]
    (spit p content)
    (is (= (serial-fold p) (range-fold p)))
    (is (= (serial-fold p) (range-fold p 4)))
    (rm p)))

(deftest w7-6-stamp-mismatch-rename-over
  (let [p (tp "victim")
        q (tp "replacement")]
    (spit p "one\ntwo\n")
    (let [r (vs.core/file-range-of p)]
      (spit q "three\nfour\nfive\n")
      (is (true? (.renameTo (java.io.File. q) (java.io.File. p))))
      (is (= :file-range/stamp-mismatch (named-throw (fn [] (fold-over r))))))
    (rm p)))

(deftest w7-7-stamp-mismatch-rewrite-size
  (let [p (tp "rewrite")]
    (spit p "one\ntwo\n")
    (let [r (vs.core/file-range-of p)]
      (spit p "one\ntwo\nthree\n")
      (is (= :file-range/stamp-mismatch (named-throw (fn [] (fold-over r))))))
    (rm p)))

(deftest w7-8-stamp-mismatch-mtime-only
  (let [p (tp "mtime")]
    (spit p "aaaa\nbbbb\n")
    (let [r (vs.core/file-range-of p)]
      (spit p "cccc\ndddd\n")
      (is (= :file-range/stamp-mismatch (named-throw (fn [] (fold-over r))))))
    (rm p)))

(deftest w7-9-split-edges
  (let [p (tp "edges")]
    (spit p "a\n\n\n\n")
    (is (= 1 (serial-fold p)))
    (is (= (serial-fold p) (range-fold p 1)))
    (is (= (serial-fold p) (range-fold p 2)))
    (is (= (serial-fold p) (range-fold p 4)))
    (rm p)))

(deftest w7-10-crlf-boundaries
  (let [p (tp "crlfb")
        content (apply str (repeat 40 "ab\r\ncd\r\n"))]
    (spit p content)
    (is (= (serial-fold p) (range-fold p 2)))
    (is (= (serial-fold p) (range-fold p 3)))
    (is (= (serial-fold p) (range-fold p 7)))
    (rm p)))

(deftest w7-11-only-newlines
  (let [p (tp "newlines")]
    (spit p "\n\n\n")
    (is (= 0 (range-fold p)))
    (is (= (serial-fold p) (range-fold p)))
    (rm p)))

(deftest w7-12-growing-file
  (let [p (tp "growing")]
    (spit p "one\ntwo\n")
    (let [r (vs.core/file-range-of p)]
      (spit p "one\ntwo\nthree\nfour\n")
      (is (= :file-range/stamp-mismatch (named-throw (fn [] (fold-over r))))))
    (rm p)))

(deftest w7-13-truncated-between-def-and-fold
  (let [p (tp "truncated")]
    (spit p "one\ntwo\nthree\n")
    (let [r (vs.core/file-range-of p)]
      (spit p "")
      (is (= :file-range/stamp-mismatch (named-throw (fn [] (fold-over r))))))
    (rm p)))

;; DEFER (the race lane, 2026-11-15): a top-level text def and its lines def are deferred by the compiler; a later
;; form that reads them reads the string and the vector they stand for
(spit "file_range_defer.txt" "x;1.0\ny;2.0\n")
(def w7-d-text (slurp "file_range_defer.txt"))
(def w7-d-lines (str/split-lines w7-d-text))
(deftest w7-14-deferred-defs-read-as-values
  (is (true? (string? w7-d-text)))
  (is (= "x;1.0\ny;2.0\n" w7-d-text))
  (is (true? (vector? w7-d-lines)))
  (is (= ["x;1.0" "y;2.0"] w7-d-lines))
  (is (= 12 (count w7-d-text)))
  (is (= "x;1.0" (first w7-d-lines)))
  (rm "file_range_defer.txt"))
