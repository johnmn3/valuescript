(ns main-fs-u64-test
  "vs.main.fs/u64: a filestat's u64 fields read as longs without Clojure's checked overflow. Under wasmtime, an ino is
   a 64-bit hash. One with its top bit set threw `integer overflow` out of stat-sig / list-names. MEASURED before
   (2026-11-30): main_test.vs walled at its b/print-sources cases on wasmtime (RUN-TRIP form 1243), and passed on the
   native engine, whose inos are small. u64 is private (two fixes of 2026-11-30 merged as the private one in
   087cff5c241), so the cases call it through its var, as Clojure tests a private fn."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]))

(def ^:private recs
  "test/vs/main/fixtures-u64.bin, raw bytes (a string literal past 0x7f would be UTF-8): little-endian u64s at 0 8 16
   24 32 40 — 0, 246, 2^63-1, all ones, 2^63, a hashed ino 0xBDBCFF0EB2B4003C — and 65040 at the unaligned 49"
  (wasi/path-read "/test/vs/main/fixtures-u64.bin"))

(def ^:private min-long (bit-shift-left 1 63))

(deftest u64-reads-little-endian
  (is (= 57 (.-length recs)) "the fixture is read, by byte")
  (is (= 0 (#'fs/u64 recs 0)))
  (is (= 246 (#'fs/u64 recs 8)))
  (is (= (bit-not min-long) (#'fs/u64 recs 16)))
  (is (= 65040 (#'fs/u64 recs 49)) "unaligned"))

(deftest u64-past-2-63-wraps-not-throws
  (testing "the top bit set: the long with the same bits, as Java's getLong"
    (is (= -1 (#'fs/u64 recs 24)))
    (is (= min-long (#'fs/u64 recs 32)))
    ;; a wasmtime-style hashed ino past 2^63: its high and low halves (0xBDBCFF0E, 0xB2B4003C) joined
    (is (= (bit-or (bit-shift-left 3183279886 32) 2998140988) (#'fs/u64 recs 40)))
    (is (neg? (#'fs/u64 recs 40)))))
