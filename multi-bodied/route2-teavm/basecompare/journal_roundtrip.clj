(ns basecompare.journal-roundtrip
  "BASE bucket: the EVJ1 write -> scan -> recover round-trip for the
   :teavm seat's eve.journal-file adapter — the standing acceptance
   for any 'EVJ1 engaged' claim on this seat (BASE-2 entry, C1
   campaign report). Engaged means replay-proven: this probe writes
   known records with the adapter's own writer, closes, reopens, and
   requires journal-scan to recover them. Shapes:
     1 clean: epochs 7/8/9 with tables of 64/64/96 bytes -> scan must
        report newest {:epoch 9, table byte-equal to the written
        table}, oldest 7, torn false.
     2 torn tail: half of an epoch-10 record appended -> newest
        stays 9, torn true (the W3 wound shape at adapter level).
     3 crc-skip: on a second file, one table byte of the epoch-8
        record is flipped after the record is built -> that record
        is skipped, the later epoch-9 record is still recovered,
        torn true (the family scan contract: a dead record must not
        hide a later good one).
   Prints one JOURNAL-ROUNDTRIP line per check and a final
   JOURNAL-ROUNDTRIP PASS DONE / FAIL line."
  (:gen-class)
  (:require [eve.journal-file :as jf]))

(defn- say [& xs]
  (apply println xs)
  (.flush System/out))

(defn- table-for [epoch n]
  (byte-array (map (fn [i] (unchecked-byte (mod (+ (* epoch 31) i) 251)))
                   (range n))))

(defn- bytes= [^bytes a ^bytes b]
  (and (some? a)
       (= (alength a) (alength b))
       (loop [i 0]
         (or (= i (alength a))
             (and (= (aget a i) (aget b i)) (recur (inc i)))))))

(def ^:private failures (atom 0))

(defn- check [label expected actual]
  (let [ok (= expected actual)]
    (when-not ok (swap! failures inc))
    (say "JOURNAL-ROUNDTRIP" label (if ok "PASS" "FAIL")
         "expected=" (pr-str expected) "actual=" (pr-str actual))))

(defn- write-records! [path specs]
  (let [fd (jf/open-journal path)]
    (doseq [[epoch table] specs]
      (jf/journal-append! fd (jf/journal-record-of epoch table))
      (jf/journal-force! fd false))
    (jf/journal-close! fd)))

(defn -main [& _]
  (say "JOURNAL-ROUNDTRIP START")
  (let [t7 (table-for 7 64) t8 (table-for 8 64) t9 (table-for 9 96)
        path "roundtrip-a.journal"]
    (write-records! path [[7 t7] [8 t8] [9 t9]])
    (let [fd (jf/open-journal path)
          scan (jf/journal-scan fd)]
      (check "clean-newest-epoch" 9 (:epoch (:newest scan)))
      (check "clean-newest-table" true (bytes= t9 (:table (:newest scan))))
      (check "clean-oldest" 7 (:oldest scan))
      (check "clean-torn" false (:torn? scan))
      (let [^bytes rec (jf/journal-record-of 10 (table-for 10 64))
            half (byte-array (quot (alength rec) 2))]
        (System/arraycopy rec 0 half 0 (alength half))
        (jf/journal-append! fd half)
        (jf/journal-force! fd false))
      (let [scan2 (jf/journal-scan fd)]
        (check "torn-newest-epoch" 9 (:epoch (:newest scan2)))
        (check "torn-flag" true (:torn? scan2)))
      (jf/journal-close! fd)))
  (let [t7 (table-for 7 64) t8 (table-for 8 64) t9 (table-for 9 96)
        path "roundtrip-b.journal"
        fd (jf/open-journal path)]
    (jf/journal-append! fd (jf/journal-record-of 7 t7))
    (let [^bytes bad (jf/journal-record-of 8 t8)
          i (int 20)]
      (aset bad i (unchecked-byte (bit-xor (int (aget bad i)) 0xFF)))
      (jf/journal-append! fd bad))
    (jf/journal-append! fd (jf/journal-record-of 9 t9))
    (jf/journal-force! fd false)
    (jf/journal-close! fd)
    (let [fd2 (jf/open-journal path)
          scan (jf/journal-scan fd2)]
      (check "crcskip-newest-epoch" 9 (:epoch (:newest scan)))
      (check "crcskip-newest-table" true (bytes= t9 (:table (:newest scan))))
      (check "crcskip-torn" true (:torn? scan))
      (jf/journal-close! fd2)))
  (if (zero? @failures)
    (say "JOURNAL-ROUNDTRIP PASS DONE")
    (say "JOURNAL-ROUNDTRIP FAIL count=" @failures))
  (say "JOURNAL-ROUNDTRIP END"))
