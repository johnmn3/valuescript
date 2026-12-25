(ns net-snapshot-test
  "P5 (eve's doc/network-atoms/IMPL-PLAN.md §4.1): the VSNP snapshot and the kernel's serial form, byte for byte — the
   expected bytes are the kernel's (vs/src/vs/kernel/wasm/eve.vs serialize_value_write, string.vs's lead bytes) and
   0621c9989:src/vs/net/remote_atom.js:170-245's layout, written by hand here, never read back from the codec."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.base.bin :as bytes]
            [vs.base.net.snapshot :as snap]))

(defn- ints [s] (bytes/ints s))

(deftest serial-forms
  (testing "the scalar forms (eve.vs:4028-4035 tags; :4117-4200 payloads)"
    (is (= [] (ints (snap/serialize-value nil))) "nil is empty")
    (is (= [0xEE 0xDB 1] (ints (snap/serialize-value false))))
    (is (= [0xEE 0xDB 2] (ints (snap/serialize-value true))))
    (is (= [0xEE 0xDB 3 7 0 0 0] (ints (snap/serialize-value 7))) "an int32, little-endian")
    (is (= [0xEE 0xDB 3 255 255 255 255] (ints (snap/serialize-value -1))))
    (is (= [0xEE 0xDB 3 0 0 0 128] (ints (snap/serialize-value -2147483648))))
    (is (= [0xEE 0xDB 4 0 0 0 0 0 0 4 64] (ints (snap/serialize-value 2.5))) "a float64: IEEE 754 bits, little-endian")
    (is (= [0xEE 0xDB 4 0 0 0 0 0 0 0 128] (ints (snap/serialize-value -0.0))))
    (is (= [0xEE 0xDB 4 0 0 0 0 0 0 0 64] (ints (snap/serialize-value 2.0))) "a whole-valued double is still a float64 (the box kind, not the value)")
    (is (= [0xEE 0xDB 5 3 97 98 99] (ints (snap/serialize-value "abc"))) "a short string: u8 length, the bytes")
    (is (= [0xEE 0xDB 5 0] (ints (snap/serialize-value ""))))
    (is (= [0xEE 0xDB 5 2 58 107] (ints (snap/serialize-value :k))) "a keyword: its ':' lead byte (string.vs KEYWORD_LEAD_BYTE)")
    (is (= [0xEE 0xDB 5 5 58 97 47 98 99] (ints (snap/serialize-value :a/bc))))
    (is (= [0xEE 0xDB 5 4 1 115 121 109] (ints (snap/serialize-value 'sym))) "a symbol: its 0x01 lead byte")
    (let [s (apply str (repeat 300 "x"))
          b (ints (snap/serialize-value s))]
      (is (= [0xEE 0xDB 6 44 1 0 0] (subvec b 0 7)) "a long string: u32 LE length 300")
      (is (= 307 (count b)))))
  (testing "a non-ASCII string is its UTF-8 bytes, measured in bytes"
    (is (= [0xEE 0xDB 5 5 99 97 102 195 169] (ints (snap/serialize-value "café")))))
  (testing "what the kernel refuses (-2) throws here"
    (is (thrown? Exception (snap/serialize-value 2147483648)))
    (is (thrown? Exception (snap/serialize-value \c))))
  (testing "every scalar round-trips"
    (doseq [v [nil false true 0 7 -1 2147483647 -2147483648 2.5 -0.0 1e300 0.1 "" "abc" "café" (apply str (repeat 300 "x")) :k :a/bc 'sym]]
      (is (= v (snap/deserialize-value (snap/serialize-value v))) (pr-str v)))))

(deftest collection-forms
  (testing "a collection is its 64-byte slot (ExtCID v3, FORMAT.md §2.1) with the page CID and inner offset zeroed: VERSION 3 @22, FLAGS active @24, the SHA @32"
    (let [s (snap/serialize-value {:x [1 2]})
          b (ints s)]
      (is (= 64 (count b)))
      (is (every? zero? (subvec b 0 22)) "no page CID, no inner offset: a reference by content")
      (is (= 3 (nth b 22)) "VERSION 3")
      (is (= 1 (bit-and 1 (nth b 24))) "ACTIVE")
      (is (= 64 (count (snap/slot-sha s))))
      (is (not= (apply str (repeat 64 "0")) (snap/slot-sha s)) "the SHA is set")))
  (testing "the same value seals to the same SHA; another value to another"
    (is (= (snap/slot-sha (snap/serialize-value {:x [1 2]})) (snap/slot-sha (snap/serialize-value {:x [1 2]}))))
    (is (not= (snap/slot-sha (snap/serialize-value {:x [1 2]})) (snap/slot-sha (snap/serialize-value {:x [1 3]})))))
  (testing "a reference by content resolves through the kernel's SHA table or the block tier (P8, unit 2.4): a value built
            here and never adopted, with no block tier installed, is the by-key fault naming its key"
    (let [s (snap/serialize-value {:x 1})
          e (try (snap/deserialize-value s) nil (catch Exception e e))]
      (is (some? e))
      (is (clojure.string/includes? (str (ex-message e)) (snap/slot-sha s)) "the fault names the block's key")
      (is (clojure.string/includes? (str (ex-message e)) "no block tier") "and says no block tier serves it"))))

(deftest snapshot-blob
  (testing "the VSNP layout: magic PNSV, the count, [klen][key][vlen][value] per entry, little-endian"
    (let [b (ints (snap/snapshot-serialize {:a 1}))]
      (is (= [0x50 0x4E 0x53 0x56] (subvec b 0 4)) "the magic 0x56534E50 LE")
      (is (= [1 0 0 0] (subvec b 4 8)))
      (is (= [6 0 0 0] (subvec b 8 12)) "klen 6: [EE DB 05 02 3A 61]")
      (is (= [0xEE 0xDB 5 2 58 97] (subvec b 12 18)))
      (is (= [7 0 0 0] (subvec b 18 22)) "vlen 7: an int32 form")
      (is (= [0xEE 0xDB 3 1 0 0 0] (subvec b 22 29)))
      (is (= 29 (count b)))))
  (testing "an empty map is the 8-byte header"
    (is (= [0x50 0x4E 0x53 0x56 0 0 0 0] (ints (snap/snapshot-serialize {})))))
  (testing "a scalar-valued map round-trips"
    (let [m {:a 1 "b" "two" :c 2.5 :d true :e nil :f :kw :g 'sym :h -7 :i ""}]
      (is (= m (snap/snapshot-deserialize (snap/snapshot-serialize m))))))
  (testing "the root key is the SHA-256 hex of the blob; a foreign or short blob reads as {}"
    (let [blob (snap/snapshot-serialize {:a 1})]
      (is (= 64 (count (snap/root-key blob))))
      (is (= (snap/root-key blob) (snap/root-key (snap/snapshot-serialize {:a 1}))))
      (is (= {} (snap/snapshot-deserialize "")))
      (is (= {} (snap/snapshot-deserialize "not a snapshot at all")))))
  (testing "the value must be a map"
    (is (thrown? Exception (snap/snapshot-serialize [1 2])))))

(deftest a-damaged-blob-is-refused
  (let [v (vec (ints (snap/snapshot-serialize {:a 1 "k" "text" :n nil}))) n (count v)
        refused (fn [f] (try (f) :answered (catch Exception e (if (re-find #"past the end" (ex-message e)) :past-the-end :refused))))]
    (testing "a length that runs past the blob's end: the last entry's, its last four bytes (nil's: 0)"
      (is (= [:past-the-end :past-the-end :past-the-end :past-the-end]
             (mapv (fn [i] (refused (fn [] (snap/snapshot-deserialize (bytes/of-ints (assoc v i 1)))))) (range (- n 4) n)))))
    (testing "a string form whose length is more than its bytes, short and long"
      (is (= :past-the-end (refused (fn [] (snap/deserialize-value (bytes/of-ints [0xEE 0xDB 5 4 104 105]))))))
      (is (= :past-the-end (refused (fn [] (snap/deserialize-value (bytes/of-ints [0xEE 0xDB 6 4 0 0 0 104 105]))))))
      (is (= "hi" (snap/deserialize-value (bytes/of-ints [0xEE 0xDB 5 2 104 105])))))
    (testing "a blob cut anywhere after its header throws, never traps"
      (is (= [] (filterv (fn [k] (= :answered (refused (fn [] (snap/snapshot-deserialize (bytes/of-ints (subvec v 0 k)))))))
                         (range 8 n)))))
    (testing "the whole blob answers"
      (is (= {:a 1 "k" "text" :n nil} (snap/snapshot-deserialize (bytes/of-ints v)))))))
