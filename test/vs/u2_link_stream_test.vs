;; gaps: TS-U2.12
;; U2 step 4, THE LINK's input (docs/type-system/U2-unboxing.md §2.2 (c); C, out/u2.md 2026-12-12 3:45 AM ET): THE LINK
;; binds a typed call by its callee's name and signature to the instance the callee's `typed` lines name, so those lines
;; reach it in the link stream — a tag-12 entry after the record's modules (vs.toolchain.records/typed-stream-entry, which
;; linkstream and evestream write), read past and answered by vs.toolchain.stream. Red before: no writer, and
;; stream/entry-end answered -1 for tag 12 (read-stream {:bad-tag 12}), so dropdel refused the stream.
(ns u2-link-stream-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.records :as records]
            [vs.toolchain.stream :as stream]))

(def raw
  (str "name vs.user/step\n"
       "inline vs.user/sq\n"
       "typed 0 long,long>long fn$t0\n"
       "typed 1 double,double>double fn$t1\n"
       "typed-call vs.user/sq long>long\n"))

(def entry (records/typed-stream-entry "vs.user/step" raw))

(deftest the-writer
  (testing "12 · namelen · name · n · (k · siglen · sig · explen · export)*"
    (is (= (b/join-bytes [(b/uleb 12) (b/uleb 12) "vs.user/step" (b/uleb 2)
                          (b/uleb 0) (b/uleb 14) "long,long>long" (b/uleb 5) "fn$t0"
                          (b/uleb 1) (b/uleb 20) "double,double>double" (b/uleb 5) "fn$t1"])
           entry)))
  (testing "a typed-call line is no typed instance: a record with none writes no entry"
    (is (nil? (records/typed-stream-entry "vs.user/g" "name vs.user/g\ntyped-call vs.user/sq long>long\n")))
    (is (nil? (records/typed-stream-entry "vs.user/h" "name vs.user/h\n"))))
  (testing "a typed line not of three fields is refused"
    (is (thrown? Exception (records/typed-stream-entry "vs.user/bad" "typed 0 long>long\n")))
    (is (thrown? Exception (records/typed-stream-entry "vs.user/bad" "typed 0 long>long fn$t0 more\n")))))

(deftest the-reader
  (let [rec (b/join-bytes [(b/uleb 1) (b/uleb 0) (b/uleb 1) (b/uleb 12) "vs.user/step" (b/uleb 0) (b/uleb 10)])
        st (b/join-bytes [rec entry (b/uleb 2) (b/uleb 0) (b/uleb 0)])]
    (is (= (count entry) (stream/entry-end entry 0)) "entry-end reads past the whole entry")
    (is (= [["vs.user/step" [[0 "long,long>long" "fn$t0"] [1 "double,double>double" "fn$t1"]]]]
           (stream/typed-entries st)))
    (let [s (stream/read-stream st)]
      (is (nil? (:bad-tag s)) "a stream with a typed entry is no bad stream")
      (is (= 1 (:records s)) "a typed entry is no record: m<k>.wasm numbering is unchanged")
      (is (= "vs.user/step" (stream/record-name s 0))))))
