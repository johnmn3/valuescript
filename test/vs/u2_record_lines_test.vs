;; U2 step 4 piece 3, THE TYPED ENTRY's record lines (docs/type-system/U2-unboxing.md §2.2 (c); written in c0b8053e6, unpinned
;; until this file): boot.vs's session prints each typed instance and typed call a form's emit noted as an X row,
;; `X <first record> 0 0 0 0 0 <ns/name> <line>`; vs.toolchain.records splits the row's text at its first space
;; (typed-row-entry), writes the lines into the named def's record after its inline lines, reads them back (typed-lines),
;; and names every callee a typed-call line names in the record's deps (typed-call-callees), so the caller's built/ stamp
;; covers the callee's record and the records check marks the caller stale when the callee changes.
(ns u2-record-lines-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.records :as records]))

(deftest an-x-row-names-its-def
  (testing "the X row's text: the def's name, then the whole line"
    (is (= ["vs.user/step" "typed 0 long,long>long fn$t0"]
           (records/typed-row-entry "vs.user/step typed 0 long,long>long fn$t0")))
    (is (= ["vs.user/caller" "typed-call vs.user/step long,long>long"]
           (records/typed-row-entry "vs.user/caller typed-call vs.user/step long,long>long"))))
  (testing "a text with no name before a space is no row"
    (is (nil? (records/typed-row-entry " typed 0 long>long fn$t0")))
    (is (nil? (records/typed-row-entry "typed")))))

(def rec
  (str "vs-record 1\n"
       "name vs.user/caller\n"
       "source src/user.vs\n"
       "inline vs.user/sq\n"
       "typed 0 long,long>long fn$t0\n"
       "typed-call vs.user/sq long>long\n"
       "typed-call vs.user/step long,long>long\n"
       "layout fam-1\n"))

(deftest a-record-reads-back-its-lines
  (testing "the typed and typed-call lines, whole, in order; no other line"
    (is (= ["typed 0 long,long>long fn$t0" "typed-call vs.user/sq long>long" "typed-call vs.user/step long,long>long"]
           (records/typed-lines rec))))
  (testing "a record with none reads none"
    (is (= [] (records/typed-lines "vs-record 1\nname vs.user/f\ninline vs.user/typed\n")))))

(deftest the-callees-the-deps-name
  (testing "every callee a typed-call line names, in order; a typed line names none"
    (is (= ["vs.user/sq" "vs.user/step"] (records/typed-call-callees (records/typed-lines rec))))
    (is (= [] (records/typed-call-callees ["typed 0 long,long>long fn$t0"])))))
