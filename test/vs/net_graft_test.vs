(ns net-graft-test
  "P7 (eve's doc/network-atoms/IMPL-PLAN.md §4.5): SwapGraft V3 and the read Bloom — the G3 vectors of VSv1's
   1b37d45e:test/eve/graft_v3_test.js transcribed (SHAs of the labels it names, epoch 7, timestamp 1700000000000), the
   byte layout asserted by offset (0621c9989:src/vs/eve/graft.js), the Bloom's four-hash rule (bloom.js), and the kernel's
   read Bloom (rt-read-tracking!) marking a lookup's node by the same rule. The codec and the Bloom are eve.net.graft's
   (U4: vs.base.net.graft, VS's copy of them, is deleted). eve's bytes are eve.bin binaries since eve's U2 (2026-12-09):
   vs.bin/->bytes reads one here as the core's binary, vs.bin/eve hands a core binary to eve."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bytes]
            [vs.bin :as vb]
            [eve.net.graft :as graft]))

(defn- sha [label] (bytes/hex (vs.core/rt-crypto-sha256 (str label))))

(defn- tracking
  "calls (thunk) with this thread's read Bloom installed (rt-read-tracking!): [its value, the Bloom's 512 bytes as a
   binary]; uninstalled when it returns or throws (was vs.base.net.graft/tracking)"
  [thunk]
  (vs.core/rt-read-tracking! true)
  (let [v (try (thunk) (catch Exception e (vs.core/rt-read-tracking! false) (throw e)))]
    [v (bytes/bin (vs.core/rt-read-tracking! false))]))

(defn- enc "the GRFT V3 bytes of m, as the core's binary" [m] (vb/->bytes (graft/encode m)))

(deftest encode-decode-round-trips
  (testing "an empty graft"
    (let [g (graft/decode (graft/encode {:old-root (sha "old") :new-root (sha "new") :epoch 7 :timestamp-ms 1700000000000}))]
      (is (= 3 (:version g)))
      (is (= 7 (:epoch g)))
      (is (= 1700000000000 (:timestamp g)))
      (is (= (sha "old") (:old-root g)))
      (is (= (sha "new") (:new-root g)))
      (is (= [] (:branch g) (:blobs g) (:retired g)))))
  (testing "a non-empty graft keeps its three lists in order"
    (let [branches [(sha "b0") (sha "b1") (sha "b2")]
          blobs [(sha "blob-a") (sha "blob-b")]
          retired [(sha "r0")]
          g (graft/decode (graft/encode {:old-root (sha "old-root") :new-root (sha "new-root") :epoch 42
                                         :branch branches :blobs blobs :retired retired}))]
      (is (= branches (:branch g)))
      (is (= blobs (:blobs g)))
      (is (= retired (:retired g)))))
  (testing "a hex SHA round-trips"
    (let [hex "0011223344556677889900aabbccddeeff00112233445566778899aabbccddeeff"]
      (is (= (subs hex 0 64) (:old-root (graft/decode (graft/encode {:old-root (subs hex 0 64) :new-root (sha "new")})))))))
  (testing "nil old root (the first swap) is 32 zero bytes"
    (is (= (apply str (repeat 64 "0")) (:old-root (graft/decode (graft/encode {:new-root (sha "n")})))))))

(deftest the-layout-by-offset
  (let [b (enc {:old-root (sha "old") :new-root (sha "new") :epoch 7 :timestamp-ms 1700000000000
                :branch [(sha "b0") (sha "b1")] :blobs [(sha "x")] :retired [(sha "r0")]})]
    (is (= (+ 100 (* 32 4)) (bytes/len b)) "fixed prefix 100 B, then 32 B per SHA")
    (is (= "54465247" (bytes/hex (bytes/slice b 0 4))) "magic 0x47524654 as a little-endian u32 (graft.js:117 setUint32(…, true))")
    (is (= [3 0] [(bytes/at b 4) (bytes/at b 5)]) "version 3, flags 0")
    (is (= 7 (bytes/read-u32le b 6)) "epoch @6")
    (is (= [(mod 1700000000000 4294967296) (quot 1700000000000 4294967296)]
           [(bytes/read-u32le b 10) (bytes/read-u32le b 14)]) "timestamp @10 (lo u32, hi u32)")
    (is (= "000000000000" (bytes/hex (bytes/slice b 18 24))) "6 reserved zero bytes")
    (is (= [(sha "old") (sha "new")] [(bytes/hex (bytes/slice b 24 56)) (bytes/hex (bytes/slice b 56 88))]) "roots @24, @56")
    (is (= [2 1 1] [(bytes/read-u32le b 88) (bytes/read-u32le b 92) (bytes/read-u32le b 96)]) "counts @88 @92 @96")
    (is (= (sha "b0") (bytes/hex (bytes/slice b 100 132))) "branches from @100")
    (is (= (sha "r0") (bytes/hex (bytes/slice b 196 228))) "then blobs, then retired")))

(deftest decode-refuses
  (let [b (enc {:old-root (sha "o") :new-root (sha "n") :branch [(sha "a") (sha "b")]})
        dec* (fn [x] (graft/decode (vb/eve x)))]
    (is (= [(sha "a") (sha "b")] (:branch (dec* b))) "undamaged, the same bytes decode")
    (is (thrown-with-msg? Exception #"bad magic" (dec* (bytes/join [(bytes/u8 0) (bytes/slice b 1 (bytes/len b))]))) "bad magic")
    (is (thrown-with-msg? Exception #"expected version 3, got 99" (dec* (bytes/join [(bytes/slice b 0 4) (bytes/u8 99) (bytes/slice b 5 (bytes/len b))]))) "wrong version")
    (is (thrown-with-msg? Exception #"short SHA lists" (dec* (bytes/slice b 0 (dec (bytes/len b))))) "short SHA lists")
    (is (thrown-with-msg? Exception #"truncated input" (dec* (bytes/slice b 0 50))) "truncated")))

(deftest graft-possible
  (let [winner (fn [m] (graft/decode (graft/encode (merge {:old-root (sha "o") :new-root (sha "n")} m))))]
    (is (true? (graft/possible? (graft/bloom []) (winner {:branch [(sha "b0") (sha "b1")] :retired [(sha "r0")]})))
        "an empty read Bloom")
    (is (true? (graft/possible? (graft/bloom [(sha "loser-r0") (sha "loser-r1")])
                                (winner {:branch [(sha "winner-b0") (sha "winner-b1")] :retired [(sha "winner-r0")]})))
        "reads disjoint from the winner's branch and retired keys")
    (is (false? (graft/possible? (graft/bloom [(sha "r0") (sha "shared-branch") (sha "r1")])
                                 (winner {:branch [(sha "w0") (sha "shared-branch") (sha "w2")]})))
        "a winner branch the loser read")
    (is (false? (graft/possible? (graft/bloom [(sha "r0") (sha "stale-read")]) (winner {:retired [(sha "stale-read")]})))
        "a retired key the loser read")
    (is (true? (graft/possible? nil (winner {:branch [(sha "b0")]}))) "no reads recorded")))

(deftest the-bloom-rule
  (let [s (sha "a-node")
        b (vb/->bytes (graft/bloom [s]))
        on (count (filter (fn [i] (not (zero? (bit-and (bytes/at b (quot i 8)) (bit-shift-left 1 (mod i 8)))))) (range 4096)))]
    (is (= 512 (bytes/len b)))
    (is (<= 1 on 4) "four positions (some may coincide)")
    (is (graft/might-contain? (graft/bloom [s]) s))
    (is (not (graft/might-contain? (graft/bloom [(sha "other")]) s)))))

(deftest the-kernel-marks-a-lookups-node
  (testing "rt-read-tracking!: a map lookup marks the node it ended in, by the same rule (eve.vs _rb_note)"
    (let [m (zipmap (range 100) (range 100))
          [v reads] (tracking (fn [] (get m 42)))]
      (is (= 42 v))
      (is (= 512 (bytes/len reads)))
      (is (some (fn [i] (not (zero? (bytes/at reads i)))) (range 512)) "the lookup marked its node")
      (is (nil? (vs.core/rt-read-tracking! false)) "uninstalled after")
      (let [[_ none] (tracking (fn [] (+ 1 2)))]
        (is (every? zero? (map (fn [i] (bytes/at none i)) (range 512))) "no lookup, no marks")))))
