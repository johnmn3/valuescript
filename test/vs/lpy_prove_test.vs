;; vs-test-timeout: 180
(ns lpy-prove-test
  "W4-B gate (c): Layer-2 proof for the miniature Python dep. inferred ⊇ proven
   on mini_paths.py, with the runtime ceiling checked in. Never weakens the
   Layer-1 tagger tests. New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.build-tags-py :as tags]
            [vs.toolchain.lpy-prove :as prove]
            [vs.toolchain.check-lpy-determinism :as det]))

(def mini-path "test-fixtures/build/mini/py/mini_paths.py")
(def mini-caps
  #{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
    "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"})

(def ceiling-path "docs/bazel-lanes/w4-basilisp/evidence/python.wasm-ceiling.edn")
(def gate-path "docs/bazel-lanes/w4-basilisp/gate-c.edn")
(def baseline-path "docs/bazel-lanes/w4-basilisp/evidence/wasi-trace/baseline.log")
(def unit-path "docs/bazel-lanes/w4-basilisp/evidence/wasi-trace/unit.log")
(def proof-path "docs/bazel-lanes/w4-basilisp/determinism-proof.edn")

(deftest parser-reads-wiggle-lines
  (testing "function, clock id, and file fd are taken from a WASMTIME_LOG line; result lines drop"
    (let [clock (prove/parse-wasi-line
                 "TRACE wiggle abi{module=\"wasi_snapshot_preview1\" function=\"clock_time_get\"}: wasmtime_wasi::p1::wasi_snapshot_preview1: id=Realtime precision=1")
          write (prove/parse-wasi-line
                 "TRACE wiggle abi{module=\"wasi_snapshot_preview1\" function=\"fd_write\"}: wasmtime_wasi::p1::wasi_snapshot_preview1: fd=Fd(5) iovs=*guest 0x1/1")
          res (prove/parse-wasi-line
               "TRACE wiggle abi{module=\"wasi_snapshot_preview1\" function=\"fd_write\"}: wasmtime_wasi::p1::wasi_snapshot_preview1: result=Ok(18)")]
      (is (= "clock_time_get" (:fn clock)))
      (is (= "Realtime" (:clock clock)))
      (is (= "fd_write" (:fn write)))
      (is (= 5 (:fd write)))
      (is (nil? res)))))

(deftest clock-and-file-fd-caps-are-refined
  (testing "Realtime proves only wall-clock; a file fd write does not prove cli stdio"
    (is (= #{"wasi:clocks/wall-clock"}
           (prove/caps-for-call {:fn "clock_time_get" :clock "Realtime"})))
    (is (= #{"wasi:clocks/monotonic-clock"}
           (prove/caps-for-call {:fn "clock_time_get" :clock "Monotonic"})))
    (let [c (prove/caps-for-call {:fn "fd_write" :fd 5})]
      (is (contains? c "wasi:io/streams"))
      (is (contains? c "wasi:filesystem/types"))
      (is (not (contains? c "wasi:cli/stdout")))
      (is (not (contains? c "wasi:cli/stderr"))))))

(deftest mini-paths-inferred-supseteq-proven
  (testing "the published inferred set covers the traced proven set; headroom is preopens + monotonic-clock"
    (let [inferred (get-in (tags/tag-file mini-path) [:caps :lpy])
          baseline (prove/parse-wasi-trace (slurp baseline-path))
          unit (prove/parse-wasi-trace (slurp unit-path))
          proven (prove/proven-set unit baseline)
          d (prove/drift inferred proven)
          filed (read-string (slurp gate-path))]
      (is (= mini-caps inferred))
      (is (seq baseline) "baseline log parsed")
      (is (seq unit) "unit log parsed")
      (is (= #{"wasi:filesystem/types" "wasi:io/streams" "wasi:clocks/wall-clock"} proven))
      (is (true? (:ok? d)))
      (is (= #{} (:extra d)))
      (is (= #{"wasi:filesystem/preopens" "wasi:clocks/monotonic-clock"} (:headroom d)))
      (is (= 5 (count inferred)))
      (is (= 3 (count proven)))
      (is (= 2 (count (:headroom d))))
      (is (= inferred (:inferred filed)))
      (is (= proven (:proven filed)))
      (is (true? (:superset? filed))))))

(deftest runtime-ceiling-is-the-import-section
  (testing "checked-in prove-module result: 42 preview1 imports, 0 unknown, 14 caps, a strict superset of the unit"
    (let [c (read-string (slurp ceiling-path))
          filed (read-string (slurp gate-path))]
      (is (= 42 (:import-count c)))
      (is (= [] (:unknown c)))
      (is (= 14 (count (:proven c))))
      (is (= 14 (:ceiling-count filed)))
      (is (contains? (:proven c) "wasi:sockets/tcp"))
      (is (contains? (:proven c) "wasi:random/random"))
      (is (contains? (:proven c) "wasi:filesystem/types"))
      (is (every? (fn [n] (contains? (:proven c) n)) (:proven filed))))))

(deftest digest-tables-and-proof-still-equal
  (testing "the .vs determinism gate agrees with the checked-in two-dir proof (never weakened)"
    (let [p (read-string (slurp proof-path))
          a (det/parse-digest-table (:digests-a p))
          b (det/parse-digest-table (:digests-b p))]
      (is (true? (det/proof-ok? p)))
      (is (true? (det/digest-tables-equal? a b)))
      (is (= "d4283cbc66a7ef3c462bbb29d39c6ca9275939a1225c77caed4e85b04a2d0c18" (:unit a)))
      (is (false? (det/digest-tables-equal? a (assoc a :unit "deadbeef")))))))
