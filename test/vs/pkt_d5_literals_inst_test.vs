(ns pkt-d5-literals-inst-test
  "UP1 literals + printer work, units 1 and 2: the reader's literals. The numeric literals — ratio, BigInt, BigDecimal
   — read, compile and print as Clojure's (packet A2's reader, landed before this work: the work pins them here). #inst
   reads as Clojure's reader reads it (clojure.instant/read-instant-date's grammar and checks) to the value Clojure's
   reader gives, a java.util.Date — here the map java.util.Date's shim makes — with inst?, inst-ms and inst-ms* over it,
   printed as Clojure prints a Date. MEASURED before (BASE 68844936c): every #inst literal stopped the compile (\"#inst is
   not supported (no instant type on this runtime)\"); inst?, inst-ms and default-data-readers were unresolved; a string
   or regex cut short read \"Unterminated string\" / \"Unterminated regex\"."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- read-error [s] (try (read-string s) :no-error (catch :default e (ex-message e))))

(deftest numeric-literal-forms
  (testing "a ratio literal is the reduced Ratio"
    (is (ratio? 1/2))
    (is (= 1/2 (/ 1 2)))
    (is (= "-3/4" (pr-str -3/4)))
    (is (= 22/7 (/ 44 14)))
    (is (= 3/2 6/4)))
  (testing "a ratio literal whose denominator divides out is an integer, a Long while it fits one"
    (is (= 2 4/2))
    (is (integer? 4/2))
    (is (not (ratio? 4/2)))
    (is (not (float? 4/2)))
    (is (= -2 -6/3))
    (is (= 0 0/7))
    (is (= "2" (pr-str 4/2)))
    (is (= "9007199254740992" (pr-str 18014398509481984/2)))
    (is (= [2 1/2] (read-string "[4/2 1/2]")))
    (is (integer? (read-string "4/2"))))
  (testing "a BigInt literal, N"
    (is (= 3000 3000N))
    (is (= "3000N" (pr-str 3000N)))
    (is (integer? 1N))
    (is (= "18446744073709551616N" (pr-str 18446744073709551616N))))
  (testing "a BigDecimal literal, M"
    (is (decimal? 0.5M))
    (is (= "0.5M" (pr-str 0.5M)))
    (is (= "-3.14M" (pr-str -3.14M)))
    (is (= "2M" (pr-str 2M))))
  (testing "quoted, inside collections, and read at run time"
    (is (= [1/2 1N 0.5M] (read-string "[1/2 1N 0.5M]")))
    (is (= "(1/2 1N 0.5M)" (pr-str (quote (1/2 1N 0.5M)))))
    (is (= :half (get {1/2 :half} (/ 2 4))))))

(deftest inst-reads-to-an-instant
  (testing "inst? answers for an #inst and for nothing else"
    (is (inst? #inst "2020-01-01T00:00:00Z"))
    (is (not (inst? "2020-01-01")))
    (is (not (inst? nil)))
    (is (not (inst? 42)))
    (is (not (inst? {:a 1})))
    (is (not (inst? (sorted-map 1 2))))
    (is (not (inst? (sorted-set :a)))))
  (testing "inst-ms is the epoch's milliseconds, a Long; inst-ms* the same"
    (is (= 0 (inst-ms #inst "1970-01-01T00:00:00Z")))
    (is (= 1000 (inst-ms #inst "1970-01-01T00:00:01Z")))
    (is (= 123 (inst-ms #inst "1970-01-01T00:00:00.123Z")))
    (is (= 1577836800000 (inst-ms #inst "2020-01-01T00:00:00Z")))
    (is (integer? (inst-ms #inst "2020-01-01T00:00:00Z")))
    (is (not (float? (inst-ms #inst "2020-01-01T00:00:00Z"))))
    (is (= -978307200000 (inst-ms #inst "1939")))
    (is (= 1577836800000 (inst-ms* #inst "2020-01-01T00:00:00Z"))))
  (testing "inst-ms of anything else is the Inst protocol's miss"
    (is (= "No implementation of method: :inst-ms* of protocol: #'clojure.core/Inst found for class: java.lang.Long"
           (try (inst-ms 42) (catch IllegalArgumentException e (ex-message e)))))
    (is (= :iae (try (inst-ms "2020") (catch IllegalArgumentException e :iae))))))

;; clojure.core's Inst protocol from a program (core.vs THE INST PROTOCOL): a record extends it by extend-protocol or
;; inline, and is then an inst. MEASURED before (work tip 797e669, the bake of a885c9e): `Inst` unresolved — jolt's
;; c2233 c2234 c2235 c2237 compile trips.
(defrecord Stamp [ms])
(extend-protocol Inst Stamp (inst-ms* [s] (:ms s)))
(defrecord InlineStamp [ms] Inst (inst-ms* [this] ms))
(defrecord Unstamped [ms])

(deftest inst-is-clojure-core-s-protocol
  (testing "Inst is a protocol whose one method is inst-ms* (c2233)"
    (is (satisfies? Inst #inst "2020-01-01T00:00:00Z"))
    (is (= (quote (:inst-ms*)) (keys (:sigs Inst))))
    (is (= (quote ([inst])) (:arglists (:inst-ms* (:sigs Inst)))))
    (is (= (quote [true (:inst-ms*) ([inst])])
           [(satisfies? Inst #inst "2020-01-01T00:00:00Z") (keys (:sigs Inst)) (:arglists (:inst-ms* (:sigs Inst)))])))
  (testing "a type that extends Inst is an inst (c2234), by extend-protocol or inline"
    (is (= [true 5 5] [(inst? (->Stamp 5)) (inst-ms (->Stamp 5)) (inst-ms* (->Stamp 5))]))
    (is (satisfies? Inst (->Stamp 5)))
    (is (= [true 7] [(inst? (->InlineStamp 7)) (inst-ms (->InlineStamp 7))])))
  (testing "satisfies? and inst? agree on non-insts, nil included (c2235)"
    (is (= [false false false false] [(satisfies? Inst 42) (inst? 42) (inst? nil) (satisfies? Inst nil)]))
    (is (not (inst? (->Unstamped 1))))
    (is (not (satisfies? Inst (->Unstamped 1)))))
  (testing "inst-ms of a record that does not extend Inst is the protocol's miss, naming the record's class"
    (is (= "java.lang.IllegalArgumentException"
           (try (inst-ms (->Unstamped 1)) (catch IllegalArgumentException e "java.lang.IllegalArgumentException"))))
    (is (re-find #"of protocol: #'clojure.core/Inst found for class: .*Unstamped$"
                 (try (inst-ms (->Unstamped 1)) (catch IllegalArgumentException e (ex-message e))))))
  (testing "inst-ms* is a protocol method var (c2237); #'Inst holds the protocol"
    (is (= [true true] [(identical? #'Inst (:protocol (meta #'inst-ms*))) (fn? inst-ms*)]))
    (is (= (quote ([inst])) (:arglists (meta #'inst-ms*))))
    (is (identical? Inst @#'Inst))
    (is (= Inst @#'clojure.core/Inst)))
  (testing "c2236 and c2239 stay as they were"
    (is (= "No implementation of method: :inst-ms* of protocol: #'clojure.core/Inst found for class: java.lang.Long"
           (try (inst-ms 42) (catch IllegalArgumentException e (ex-message e)))))
    (is (= [false false] [(inst? (sorted-map 1 2)) (inst? (sorted-set :a))]))))

(deftest inst-timestamps-are-clojure-instant-s
  (testing "a missing field takes its least value"
    (is (= #inst "2020" #inst "2020-01-01T00:00:00.000Z"))
    (is (= #inst "2020-03" #inst "2020-03-01T00:00:00Z"))
    (is (= #inst "2020-03-15" #inst "2020-03-15T00:00:00Z"))
    (is (= #inst "2020-03-15T10" #inst "2020-03-15T10:00:00Z"))
    (is (= #inst "2020-03-15T10:20" #inst "2020-03-15T10:20:00Z")))
  (testing "an offset shifts the instant to UTC; -00:00 and Z are UTC"
    (is (= #inst "2020-01-01T01:00:00+01:00" #inst "2020-01-01T00:00:00Z"))
    (is (= #inst "2019-12-31T23:00:00-01:00" #inst "2020-01-01T00:00:00Z"))
    (is (= #inst "2020-01-01T00:00:00-00:00" #inst "2020-01-01T00:00:00Z"))
    (is (= #inst "2020-01-01T05:30:00+05:30" #inst "2020-01-01T00:00:00Z"))
    (is (= #inst "2020-01-01-01:00" #inst "2020-01-01T01:00:00Z")))
  (testing "a fraction's first three digits are the milliseconds"
    (is (= 1500 (inst-ms #inst "1970-01-01T00:00:01.5Z")))
    (is (= 1999 (inst-ms #inst "1970-01-01T00:00:01.999999999Z"))))
  (testing "a leap day of a leap year, and second 60 at minute 59, are valid"
    (is (inst? #inst "2024-02-29"))
    (is (inst? #inst "2000-02-29"))
    (is (= #inst "2010-01-02T00:00:00Z" #inst "2010-01-01T23:59:60Z")))
  (testing "off the grammar or out of range: a reader error with clojure.instant's message"
    (is (= "Unrecognized date/time syntax: garbage" (read-error "#inst \"garbage\"")))
    (is (= "Unrecognized date/time syntax: 2020-1-1" (read-error "#inst \"2020-1-1\"")))
    (is (= "Unrecognized date/time syntax: 2020-01-01T10:00:00Zjunk" (read-error "#inst \"2020-01-01T10:00:00Zjunk\"")))
    (is (= "failed: (<= 1 months 12)" (read-error "#inst \"2020-13-01\"")))
    (is (= "failed: (<= 1 days (days-in-month months (leap-year? years)))" (read-error "#inst \"2010-02-29\"")))
    (is (= "failed: (<= 1 days (days-in-month months (leap-year? years)))" (read-error "#inst \"1900-02-29\"")))
    (is (= "failed: (<= 0 hours 23)" (read-error "#inst \"2010-01-01T24:00:00\"")))
    (is (= "failed: (<= 0 seconds (if (= minutes 59) 60 59))" (read-error "#inst \"2010-01-01T10:20:60\"")))
    (is (= "failed: (<= 0 offset-hours 23)" (read-error "#inst \"2020-01-01T00:00:00+24:00\"")))))

(deftest an-instant-is-a-value
  (testing "equal by instant, unequal otherwise, a map key"
    (is (= #inst "2020-01-01T00:00:00Z" #inst "2020-01-01T00:00:00.000Z"))
    (is (not (= #inst "2020-01-01T00:00:00Z" #inst "2020-01-01T00:00:01Z")))
    (is (= :v (get {#inst "2020-01-01T00:00:00Z" :v} #inst "2020-01-01T00:00:00.000Z")))
    (is (= 2 (count (set [#inst "2020" #inst "2021" #inst "2020-01-01"])))))
  (testing "quoted, it is the same instant (Clojure's reader builds it: no tagged form)"
    (is (inst? (second (quote (f #inst "1939")))))
    (is (= #inst "1939" (second (quote (f #inst "1939"))))))
  (testing "read at run time, the same instant"
    (is (= #inst "2020-01-01T00:00:00Z" (read-string "#inst \"2020-01-01T00:00:00.000-00:00\"")))
    (is (inst? (first (read-string "[#inst \"2020\"]")))))
  (testing "printed as Clojure prints a java.util.Date: UTC, milliseconds, -00:00"
    (is (= "#inst \"2020-01-01T00:00:00.000-00:00\"" (pr-str #inst "2020-01-01T00:00:00Z")))
    (is (= "#inst \"1970-01-01T00:00:00.123-00:00\"" (pr-str #inst "1970-01-01T00:00:00.123Z")))
    (is (= "#inst \"1939-01-01T00:00:00.000-00:00\"" (pr-str #inst "1939")))
    (is (= "(f #inst \"1939-01-01T00:00:00.000-00:00\")" (pr-str (quote (f #inst "1939")))))
    (is (= "[#inst \"2024-02-29T12:34:56.789-00:00\"]" (pr-str [#inst "2024-02-29T13:34:56.789+01:00"])))
    (is (= "#inst \"0099-12-31T23:59:59.999-00:00\"" (pr-str #inst "0099-12-31T23:59:59.999Z")))
    (is (= #inst "2020-01-01" (read-string (pr-str #inst "2020-01-01"))))))

(deftest default-data-readers-reads-inst
  (is (fn? (get default-data-readers (quote inst))))
  (is (= #inst "2020" ((get default-data-readers (quote inst)) "2020"))))

(deftest a-string-cut-short-is-an-eof-error
  (is (= "EOF while reading string" (read-error "\"ab\\")))
  (is (re-find #"EOF" (read-error "\"ab")))
  (is (= "EOF while reading regex" (read-error "#\"ab"))))

(deftest a-regex-inside-quoted-data
  (testing "quoted data keeps a regex: printed, its source, and it matches"
    (is (= "[1 #\"a+b\"]" (pr-str (quote [1 #"a+b"]))))
    (is (= "a+b" (str (second (quote [1 #"a+b"])))))
    (is (= "aab" (re-find (second (quote (f #"a+b"))) "xaab"))))
  (testing "is quotes its form, a regex in it included"
    (is (re-find #"a+" "baa"))))

(deftest str-of-a-java-object-is-its-tostring
  (testing "an ex-info: <class>: <message> <data>"
    (is (= "clojure.lang.ExceptionInfo: boom {:a 1}" (str (ex-info "boom" {:a 1})))))
  (testing "an object of a shim's class, whatever order the namespace's forms were analyzed in"
    (is (= "http://e.com" (str (java.net.URI. "http://e.com"))))
    (is (= "<http://e.com>" (str "<" (java.net.URI. "http://e.com") ">")))))
