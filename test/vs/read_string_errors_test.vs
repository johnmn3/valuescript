(ns read-string-errors-test
  (:require [clojure.test :refer [deftest is testing]]))

;; sim-fixes-2 D2c: `read-string` on malformed text throws a CATCHABLE reader exception — the ex-info
;; {:message <the reader's text> :data {:type :reader-exception :line L :col C}} — never the uncatchable
;; `unreachable` trap (rc 134) it ended in before (MEASURED on the work's B0 builder, 2026-10-03: every input
;; below but the last three groups of controls ended the program, `try` notwithstanding). `#=` is refused,
;; never evaluated; `#js` is refused (this runtime has no JavaScript host). `#inst` reads as Clojure's reader reads it
;; (UP1 D5, reader.vs vs-read-inst); a timestamp off clojure.instant's grammar or out of its ranges is a reader error
;; with clojure.instant's message.

(defn- read-error
  "the reader exception `read-string` throws on s (its message and data), or [:read <value>] when it reads"
  [s]
  (try [:read (read-string s)]
       (catch :default e [(ex-message e) (ex-data e)])))

(defn- message [s] (first (read-error s)))
(defn- kind [s] (:type (second (read-error s))))

(deftest the-task-inputs-are-catchable
  (testing "#= is refused, never evaluated"
    (is (= "#= is not supported (no read-time eval)" (message "#=(+ 1 2)")))
    (is (= :reader-exception (kind "#=(+ 1 2)")))
    (is (= "#= is not supported (no read-time eval)" (message "#=foo"))))
  (testing "#inst off clojure.instant's grammar, or out of its ranges, is a reader error with its message"
    (is (= "Unrecognized date/time syntax: garbage" (message "#inst \"garbage\"")))
    (is (= :reader-exception (kind "#inst \"garbage\"")))
    (is (= "failed: (<= 1 days (days-in-month months (leap-year? years)))" (message "#inst \"2010-02-29\"")))
    (is (= "failed: (<= 0 hours 23)" (message "#inst \"2010-01-01T24:00:00\""))))
  (testing "an unclosed list"
    (is (= "EOF while reading, expected )" (message "(1 2")))
    (is (= :reader-exception (kind "(1 2"))))
  (testing "an unterminated string: Clojure's EOF error"
    (is (= "EOF while reading string" (message "\"unterminated")))
    (is (= "EOF while reading string" (message "\"ab\\")))
    (is (= :reader-exception (kind "\"unterminated")))))

(deftest every-reader-error-is-catchable
  ;; LispReader's UnmatchedDelimiterReader, as read-string reads since UP1 finish unit 4 (JVM 1.12.0: "Unmatched delimiter: )")
  (is (= "Unmatched delimiter: )" (message ")")))
  (is (= "EOF while reading regex" (message "#\"abc")))
  (is (= :reader-exception (kind ":")))
  (is (= "Unexpected EOF after \\" (message "\\")))
  (is (= "Unknown symbolic value: ##Foo" (message "##Foo")))
  (is (= "EOF while reading, expected ]" (message "[1 2")))
  (is (= "EOF while reading, expected }" (message "{:a")))
  (is (= "EOF while reading, expected )" (message "#?(:clj 1")))
  (is (= "Unexpected EOF after #" (message "#")))
  (is (= "Map literal must contain an even number of forms" (message "{:a 1 :b}"))))

(deftest js-literals-are-refused
  (is (= "#js is not supported (no JavaScript host on this runtime)" (message "#js {:a 1}")))
  (is (= "#js is not supported (no JavaScript host on this runtime)" (message "#js [1 2]")))
  (is (= :reader-exception (kind "#js {:a 1}"))))

(deftest the-error-carries-its-position
  ;; the cursor where the reader stopped: "(1\n 2" ends at line 2, column 3
  (let [d (second (read-error "(1\n 2"))]
    (is (= 2 (:line d)))
    (is (= 3 (:col d))))
  (is (= 1 (:line (second (read-error ")"))))))

(deftest reading-goes-on-after-a-caught-error
  (is (= [:read {:a [1 2 "x"]}] (read-error "{:a [1 2 \"x\"]}")))
  (is (= [:read '(1 2)] (read-error "(1 2)")))
  (is (= [:read 42] (read-error "42")))
  ;; an empty string is EOF to read-string, as on the JVM (1.12.0: RuntimeException "EOF while reading"; UP1 finish unit 4)
  (is (= "EOF while reading" (message ""))))
