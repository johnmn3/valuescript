(ns eve-disk-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.eve-disk :as ed]))

;; vs-test-timeout: 180 — MEASURED 2026-10-16, alone: this file compiles in 9.5 s on main's builder and in 39.5 s on
;; `integration-port-gap-2026-10-13`'s (c1cf93d7; 2.36 MB linked against 0.83 MB); under load that compile
;; reached the runner's 60 s default once (WALLED, compile rc 124). The run itself is under 2 s on both.

;; vs.eve-disk and the mmap arms, pinned without a host. test/coop-atom (COOP-ATOM-REPORT.md) runs the wasm participant
;; against eve's own JVM, Node and bb over shared files; this file holds what those runs depend on and a plain
;; `wasmtime run` can check:
;;   * the EVE scalar bytes and the HAMT key hash every runtime sharing an atom must agree on byte for byte — each
;;     expected value is eve's own, MEASURED with babashka over eve ed9fe50 (2026-10-07): eve.mem/value->eve-bytes and
;;     eve.hamt-util/portable-hash-bytes;
;;   * a foreign run — (mmap/reserve! n), the window a host maps a file over — leaves the slab allocator: the run's
;;     marker (alloc.vs FOREIGN_MAGIC 'FRGN', then its region count), and the kernel's region walks stepping over a
;;     page header planted inside it (before the walk skip they adopted it; with a file mapped there and past the
;;     file's end the read itself faulted: SIGBUS at a region start, vs-eve-host's report).

(def ^:private REGION 1048576)

(def ^:private golden
  [[5 [238 219 3 5 0 0 0]]
   [-7 [238 219 3 249 255 255 255]]
   [2147483647 [238 219 3 255 255 255 127]]
   [2147483648 [238 219 15 0 0 0 128 0 0 0 0]]
   [4294967296123 [238 219 15 123 0 0 0 232 3 0 0]]
   [-4294967296123 [238 219 15 133 255 255 255 23 252 255 255]]
   [3.25 [238 219 4 0 0 0 0 0 0 10 64]]
   [2.0 [238 219 4 0 0 0 0 0 0 0 64]]
   [true [238 219 2]]
   [false [238 219 1]]
   ["hi" [238 219 5 2 104 105]]
   ["héllo" [238 219 5 6 104 195 169 108 108 111]]
   [:admin [238 219 7 5 97 100 109 105 110]]
   [:eve/coop [238 219 9 3 101 118 101 4 99 111 111 112]]
   ['wasm [238 219 12 4 119 97 115 109]]
   ['a/b [238 219 13 1 97 1 98]]
   ;; round 2 (COOP-ATOM-REPORT-ROUND2.md), MEASURED with babashka over eve 10760f1 the same way: an instant and a UUID
   ;; under their own tags (before: written as HAMT maps — VS's are maps — and read back as {:eve/date …}), and a
   ;; collection key in the flat form eve's JVM writes (before: refused, and 0xEF unreadable)
   [#uuid "6ba7b810-9dad-11d1-80b4-00c04fd430c8" [238 219 11 107 167 184 16 157 173 17 209 128 180 0 192 79 212 48 200]]
   [#inst "2026-10-15T12:00:00.000-00:00" [238 219 14 0 0 160 239 246 19 122 66]]
   [[1 2] [238 219 239 2 0 0 0 7 0 0 0 238 219 3 1 0 0 0 7 0 0 0 238 219 3 2 0 0 0]]
   [["a" :b] [238 219 239 2 0 0 0 5 0 0 0 238 219 5 1 97 5 0 0 0 238 219 7 1 98]]
   [#{1} [238 219 238 1 0 0 0 7 0 0 0 238 219 3 1 0 0 0]]
   [{:a 1} [238 219 237 1 0 0 0 5 0 0 0 238 219 7 1 97 7 0 0 0 238 219 3 1 0 0 0]]])

(deftest scalar-bytes-are-eves
  (doseq [[v bs] golden]
    (is (= bs (ed/eve-bytes v)) (pr-str v))))

(deftest scalar-bytes-read-back
  (doseq [[v bs] golden]
    (is (= v (ed/eve-value bs)) (pr-str v)))
  (testing "a Long stays a Long and a Double a Double: the tag follows the number's kind (vs.core/num-float?), not
            the vs.* double? — MEASURED before: 4294967296123 went out as FLOAT64 and eve's JVM read 4.294967296123E12"
    (is (= 15 (nth (ed/eve-bytes 4294967296123) 2)))
    (is (= 4 (nth (ed/eve-bytes 2.0) 2)))
    (is (int? (ed/eve-value (ed/eve-bytes 4294967296123))))
    (is (double? (ed/eve-value (ed/eve-bytes 2.0))))))

(deftest key-hash-is-eves
  (doseq [[k h] [[:counter -1005010436] [:accounts 490889635] ["a0" 579953423] ["a9" 1534607394]
                 [:eve/coop -1989654781] ["héllo" -744871897] [5 -419383645] [4294967296123 -205277661]
                 [[1 2] 181556959] [{:a 1} -1209283870] [#{1} 1692282018]
                 [#uuid "6ba7b810-9dad-11d1-80b4-00c04fd430c8" -1590490398]
                 [#inst "2026-10-15T12:00:00.000-00:00" -529079107]]]
    (is (= h (ed/key-hash k)) (pr-str k))))

;; THE ONE BINARY ENCODING (docs/binary-native.md §7.1): a binary (B1) is eve's bytes scalar [EE DB 28][len varint][bytes]
;; both ways — eve's JVM codec (af8fd4e) writes a byte[] so, MEASURED 2026-11-24 2:24 AM ET
;; (test-hosts/eve-mmap/progs/binary_disk_jvm.clj chunk): value->eve-bytes of 01 00 ff c3 28 80 is eedb28060100ffc32880,
;; of 200 bytes eedb28c801…, and eve.hamt-util/portable-hash-bytes of the first 67316247
(deftest binary-is-eves-bytes-scalar
  (let [b (binary 1 0 255 195 40 128)]
    (is (= [238 219 40 6 1 0 255 195 40 128] (ed/eve-bytes b)))
    (is (= [238 219 40 0] (ed/eve-bytes (binary))))
    (let [big (binary (byte-array (map #(unchecked-byte (mod (* 7 %) 256)) (range 200))))
          e (ed/eve-bytes big)]
      (is (= 205 (count e)))
      (is (= [238 219 40 200 1 0 7 14] (subvec e 0 8)) "a run past 127 bytes takes a two-byte varint")
      (is (= big (ed/eve-value e))))
    (testing "read back: a fresh binary, = the one written, never a string"
      (let [v (ed/eve-value [238 219 40 6 1 0 255 195 40 128])]
        (is (binary? v))
        (is (= b v))
        (is (not (string? v)))))
    (is (= (binary) (ed/eve-value [238 219 40 0])))
    (is (= 67316247 (ed/key-hash b)) "a binary key hashes as eve's JVM hashes a byte[] key")))

;; [hash shift index] — eve's test/eve/hamt_util_test.cljc's mask-rows: bits [shift, shift+5) of the hash's 32-bit
;; pattern, computed in Python ((h & 0xFFFFFFFF) >> shift & 0x1f). 642791526 and -430950298 are the hashes of the int
;; keys 371 and 53312, equal in their low 30 bits, so the two meet in a node at shift 30 — where the JVM, before eve's
;; §6, indexed 53312 at slot 31 and CLJS at slot 3. vs.eve-disk answers 3 (its 32-bit bit rows); this file's own
;; namespace, a user namespace, computes (bit-and (unsigned-bit-shift-right -430950298 30) 31) as 31 (64-bit longs,
;; MEASURED 2026-10-16), so the rows go through ed/mask-hash, the function the trie's three index sites share.
(deftest mask-hash-reads-the-32-bit-pattern
  (is (= 642791526 (ed/key-hash 371)))
  (is (= -430950298 (ed/key-hash 53312)))
  (doseq [[h s want] [[642791526 0 6] [642791526 5 3] [642791526 25 19] [642791526 30 0]
                      [-430950298 0 6] [-430950298 5 3] [-430950298 25 19] [-430950298 30 3]
                      [-1981046296 0 8] [-1981046296 5 15] [-1981046296 25 4] [-1981046296 30 2]
                      [-1 0 31] [-1 5 31] [-1 25 31] [-1 30 3]
                      [-2147483648 0 0] [-2147483648 5 0] [-2147483648 25 0] [-2147483648 30 2]
                      [2147483647 0 31] [2147483647 5 31] [2147483647 25 31] [2147483647 30 1]
                      [0 0 0] [0 30 0] [1 0 1] [1 5 0]]]
    (is (= want (ed/mask-hash h s)) (str "(mask-hash " h " " s ")"))))

;; [dbm nbm hash shift bit] — the bit a key takes in an existing node (eve.hamt-util/node-bit, pinned on the JVM by
;; eve's test/eve/jvm_legacy_index_test.clj): a JVM or bb build before eve's §6 put a negative hash 28 slots up at
;; shift 30 (53312 at slot 31, bit 2^31 — -2147483648 as the node's i32 bitmap holds it).
(deftest node-bit-finds-pre-fix-slots
  (doseq [[dbm nbm h s want] [[0 0 -430950298 30 8]                       ;; a new key: the 32-bit pattern's slot
                              [8 0 -430950298 30 8]                       ;; written there
                              [0 -2147483648 -430950298 30 -2147483648]   ;; a pre-fix child at slot 31
                              [-2147483648 0 -430950298 30 -2147483648]   ;; a pre-fix entry at slot 31
                              [-2147483648 8 -430950298 30 8]             ;; both: the pattern's slot wins
                              [0 -2147483648 642791526 30 1]              ;; a non-negative hash never moved
                              [0 -2147483648 -430950298 25 524288]]]      ;; nor did any shift below 30
    (is (= want (ed/node-bit dbm nbm h s)) (str "(node-bit " dbm " " nbm " " h " " s ")"))))

(deftest reserve-marks-a-foreign-run
  (let [a (mmap/reserve! (* 3 REGION))
        run (- a 65536)]
    (is (= 0 (mod (- run 65536) REGION)) "the run starts on a region (the slab header is 64 KiB, regions 1 MiB)")
    (is (= 1313296966 (mmap/i32 run)) "'FRGN' at the run's first byte")
    (is (= 4 (mmap/i32 (+ run 4))) "the run's region count: ceil((3 MiB + 64 KiB) / 1 MiB)")
    (testing "the window is plain memory the arms read and write"
      (mmap/i64! a 4294967296123)
      (is (= 4294967296123 (mmap/i64 a)))
      (mmap/f64! (+ a 8) 3.25)
      (is (= 3.25 (mmap/f64 (+ a 8))))
      (mmap/store-i32! (+ a 16) 41)
      (is (= 41 (mmap/cas-i32! (+ a 16) 41 42)) "a CAS answers the witness")
      (is (= 42 (mmap/load-i32 (+ a 16))))
      (is (= 42 (mmap/cas-i32! (+ a 16) 41 43)) "a failed CAS answers the witness and stores nothing")
      (is (= 42 (mmap/load-i32 (+ a 16))))
      (is (= 42 (mmap/add-i32! (+ a 16) 8)) "an add answers the old value")
      (is (= 50 (mmap/load-i32 (+ a 16))))
      (is (= 6 (mmap/bytes! (+ a 32) "héllo")) "bytes! answers the UTF-8 byte count")
      (is (= "héllo" (mmap/bytes (+ a 32) 6))))))

;; (js/kr.alloc_class_audit): the live blocks of classes 0-14 by bitmap count, then the regions of classes 0-15
;; (retire_oracle_rows_test.vs). An audit's own answer is a vector whose blocks the next audit counts: two audits back
;; to back measure that footprint, and it is subtracted.
(defn- audit [] (js/kr.alloc_class_audit))
(defn- deltas [a0 a1] (mapv (fn [i] (- (nth a1 i) (nth a0 i))) (range 32)))

(deftest allocator-walks-step-over-a-foreign-run
  (let [a (mmap/reserve! (* 2 REGION))
        fake (+ (- a 65536) REGION)          ;; the run's second region start: a mapped file's bytes, in a host
        x (audit)
        a0 (audit)
        self (deltas x a0)]
    ;; a class-13 page header (alloc.vs page header v2): PAGE_MAGIC · CLASS_IDX 13 · BLOCK_SIZE 4224 · PAGE_SIZE ·
    ;; TOTAL_BLKS 64 · BM_OFF 64 · DATA_OFF 128 · a bitmap of 8 live blocks
    (mmap/i32! fake 1346455365)
    (mmap/i32! (+ fake 20) 13)
    (mmap/i32! (+ fake 24) 4224)
    (mmap/i32! (+ fake 28) REGION)
    (mmap/i32! (+ fake 32) 64)
    (mmap/i32! (+ fake 36) 64)
    (mmap/i32! (+ fake 40) 128)
    (mmap/u8! (+ fake 64) 255)
    (let [d (mapv - (deltas a0 (audit)) self)]
      (is (= 0 (nth d 13)) "no class-13 live block counted from the planted page")
      (is (= 0 (nth d (+ 16 13))) "no class-13 region counted for it"))
    (is (= 1346455365 (mmap/i32 fake)) "the walk wrote nothing there")
    (is (= 255 (mmap/u8 (+ fake 64))))))

;; eve's own byte fixtures (eve's test/eve/fixtures/eve-bytes.edn, eve's doc/unification/FORMAT-DECISIONS.md §5): every
;; value's bytes and HAMT hash, generated from eve's JVM codec and run there on the JVM, bb and Node
;; (eve.eve-bytes-fixture-test). This is the wasm host's run of the same rows: encode, decode, hash. VS's number model
;; is the JVM's (a Long is never a Double, an int64 is exact), so every row applies here — the three rows eve marks
;; :hosts #{:clj :bb} included.
;; The rows are read from vs/test/vs/fixtures/eve-bytes.edn, a byte-identical copy of eve's file (eve's gen-fixtures.clj
;; writes eve's; when eve regenerates it, copy it here — eve's test/eve/fixtures/README.md keeps the same rule for
;; ValueScript's vsv2-blocks fixtures in the other direction). The copy is what the run can reach: `vs test` preopens the
;; working directory as the guest's `/` (scripts/vs-wasm-leg, TEST CONTRACT), so from vs/ a `../eve/…` path is outside the
;; preopen and the read fails — MEASURED 2026-10-25: the arms "eve's test/…" and "eve's test/…" left rows nil from vs/, the
;; file 122 passed / 1 failed with every fixture row unasserted. The two arms are net_fixtures_test.vs's: vs/ and the
;; repository root as the working directory.
(def ^:private fixture-paths ["test/vs/fixtures/eve-bytes.edn" "vs/test/vs/fixtures/eve-bytes.edn"])

(defn- read-fixtures []
  (some (fn [p] (try (read-string (slurp p)) (catch Exception _ nil))) fixture-paths))

(def ^:private HEX "0123456789abcdef")
(def ^:private HEXD (zipmap (map str HEX) (range 16)))

(defn- hex [bs]
  (apply str (map (fn [b] (str (subs HEX (quot b 16) (inc (quot b 16))) (subs HEX (mod b 16) (inc (mod b 16))))) bs)))

(defn- unhex [s]
  (mapv (fn [i] (+ (* 16 (HEXD (subs s (* 2 i) (+ 1 (* 2 i))))) (HEXD (subs s (+ 1 (* 2 i)) (+ 2 (* 2 i))))))
        (range (quot (count s) 2))))

(defn- same-value? [a b]
  (if (inst? a) (and (inst? b) (= (inst-ms a) (inst-ms b))) (= a b)))

(deftest eve-byte-fixtures
  (let [rows (read-fixtures)]
    (is (= 71 (count rows)) "eve's fixture file is read, all 71 rows (eve.codec §8's numbers included)")
    (doseq [{:keys [value bytes hash note]} rows]
      (testing note
        (is (= bytes (hex (ed/eve-bytes value))) (str "encode " (pr-str value)))
        (is (same-value? value (ed/eve-value (unhex bytes))) (str "decode " bytes))
        (when hash
          (is (= hash (ed/key-hash value)) (str "hash of " (pr-str value))))))))

(deftest shift-30-keys
  (testing "eve FORMAT-DECISIONS.md §6's pair: hashes sharing their low 30 bits, so a map of the two reaches shift 30"
    (is (= 642791526 (ed/key-hash 371)))
    (is (= -430950298 (ed/key-hash 53312)))))

(deftest long-symbol-has-no-encoding
  (testing "a symbol segment past 255 UTF-8 bytes has no encoding (FORMAT-DECISIONS.md §4, seam map L-40)"
    (is (thrown? Exception (ed/eve-bytes (symbol (apply str (repeat 256 "s"))))))
    (is (thrown? Exception (ed/eve-bytes (symbol "ns" (apply str (repeat 256 "s"))))))
    (is (thrown? Exception (ed/eve-bytes (symbol (apply str (repeat 256 "n")) "s"))))
    (is (= 259 (count (ed/eve-bytes (symbol (apply str (repeat 255 "s")))))) "255 bytes is the last that fits")))

;; FORMAT-DECISIONS §12 (the slot table grows, L24 2026-10-24) is checked under the mmap embedder — `vs test` serves none:
;; vs/test-hosts/eve-mmap/registry_test.py (10,000 named atoms in one domain, reopened).

;; K2 (B0's 2026-10-24 11:10 AM ET entry): a SCALAR root written whole reads back whole. write-root! stores a
;; scalar root as the block [0x01][EVE bytes]; read-root read it over (nth (conj SIZES 1) class) − 1 bytes, which for a
;; class-6 block (any scalar root past 1 KiB: a long string) is 0 bytes — the value read back nil. MEASURED on the
;; broker (build1): an app spec's text written as an atom's root read back nil. A domain is files mapped through
;; vs-eve-host's doorbell, so the write-and-read half runs there, with EVE_DISK_TEST_STATE an --eve-root:
;;   vs-eve-host --dir S::/ --eve-root S --env EVE_DISK_TEST_STATE=S eve_disk_test.wasm
;; Under a plain `wasmtime run` (no doorbell) the row holds the host contract instead: joining a domain throws.
(deftest a-scalar-root-reads-back-whole
  (let [state (System/getenv "EVE_DISK_TEST_STATE")]
    (if (and (System/getenv "VS_EVE_DOORBELL") state)
      (let [long-text (apply str (repeat 3000 "k2 "))       ;; 9,000 bytes: a class-6 block
            base (str state "/k2")
            d (ed/join! base)]
        (try
          (ed/reset-value! (ed/named-atom d "k2/long") long-text)
          (ed/reset-value! (ed/named-atom d "k2/short") "short")   ;; a class 0..5 block: the control
          (ed/reset-value! (ed/named-atom d "k2/int") 4294967296123)
          (testing "read through the writing domain"
            (is (= long-text (ed/value (ed/named-atom d "k2/long"))) "a 9,000-byte string root reads back whole")
            (is (= "short" (ed/value (ed/named-atom d "k2/short"))))
            (is (= 4294967296123 (ed/value (ed/named-atom d "k2/int")))))
          (finally (ed/close! d)))
        (let [d2 (ed/join! base)]
          (try
            (testing "read through a second join of the same files"
              (is (= 9000 (count (ed/value (ed/named-atom d2 "k2/long")))))
              (is (= long-text (ed/value (ed/named-atom d2 "k2/long")))))
            (finally (ed/close! d2)))))
      (is (thrown? Exception (ed/join! "/eve-disk-test-no-host/k2"))
          "without vs-eve-host's doorbell a domain cannot be joined (vs.mmap throws, naming the host)"))))
