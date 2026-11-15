(ns net-fixtures-test
  "G1's corpus, read back by the host that wrote it (eve's doc/network-atoms/IMPL-PLAN.md §2.3):
   vs/test/vs/fixtures/vsv2-blocks.edn (eve's test/eve/fixtures/vsv2-blocks.edn is a symlink to it) — every block's SHA re-derived from its image (sha256 of the masked
   [tag][payload] bytes, kernel eve.vs seal_block, through the kernel's rt-crypto-sha256), every row's root among
   its blocks, the G2 pairs present, the corpus the plan names. The EVE consumers (eve's test/eve/net/
   codec_fixture_test.cljc, Phase 4) read the same file."
  (:require [clojure.test :refer [deftest is testing]]))

(def fixture-paths ["test/vs/fixtures/vsv2-blocks.edn" "vs/test/vs/fixtures/vsv2-blocks.edn"])

(defn- read-fixtures []
  (some (fn [p] (try (read-string (slurp p)) (catch Exception _ nil))) fixture-paths))

;; bytes on this leg: a byte string, built from one-byte strings (vs.core/rt-byte) joined with vs.core/rt-bytes as a
;; balanced tree — never `str`, which re-encodes binary pieces as text (scripts/gen-net-fixtures.vs BYTES)
(defn- join-range [v from to]
  (let [n (- to from)]
    (cond (<= n 0) ""
          (= n 1) (nth v from)
          :else (let [h (+ from (quot n 2))] (vs.core/rt-bytes (join-range v from h) (join-range v h to))))))

(def ^:private HEXD (zipmap (map str "0123456789abcdef") (range 16)))

(defn- unhex
  "the bytes of a hex string, a byte string"
  [s]
  (let [n (quot (count s) 2)
        pieces (persistent! (loop [i 0 tv (transient [])]
                              (if (< i n)
                                (recur (inc i) (conj! tv (vs.core/rt-byte (+ (* 16 (HEXD (subs s (* 2 i) (+ 1 (* 2 i)))))
                                                                             (HEXD (subs s (+ 1 (* 2 i)) (+ 2 (* 2 i))))))))
                                tv)))]
    (join-range pieces 0 n)))

(def ^:private HEX "0123456789abcdef")
(defn- hex [s]
  (loop [i 0 acc ""]
    (if (< i (.-length s))
      (let [b (.charCodeAt s i)] (recur (inc i) (str acc (.charAt HEX (quot b 16)) (.charAt HEX (mod b 16)))))
      acc)))

(defn- sha-hex [bytes] (hex (vs.core/rt-crypto-sha256 bytes)))

(defn- xor-ee [h]
  (let [b (unhex h)] (hex (join-range (mapv (fn [i] (vs.core/rt-byte (bit-xor 0xEE (.charCodeAt b i)))) (range 32)) 0 32))))

(deftest vsv2-block-fixtures
  (let [rows (read-fixtures)]
    (is (vector? rows) "the fixture file is read")
    (is (>= (count rows) 20) (str "the corpus: " (count rows) " rows"))
    (doseq [row rows]
      (testing (:name row)
        (is (string? (:value row)))
        (if (false? (:portable? row))
          (is (and (string? (:error row)) (empty? (:blocks row))) "a refused row names its refusal and carries no blocks")
          (do
            (is (= 64 (count (:root row))) "a root key")
            (is (contains? (set (map :sha (:blocks row))) (:root row)) "the root is among the blocks")
            (doseq [b (:blocks row)]
              (let [d (sha-hex (unhex (:image b)))]
                (is (= (:sha b) (if (= :set-root (:kind b)) (xor-ee d) d))
                    (str (:kind b) " blob hashes to its key (a set root: XOR 0xEE..)"))))))))
    (testing "the G2 vectors: key/hash pairs from every map node; value blobs with their heads and keys"
      (let [pairs (mapcat :keys rows)
            leaves (mapcat :leaves rows)]
        (is (> (count pairs) 300) (str (count pairs) " key pairs"))
        (is (every? (fn [p] (and (= 32 (count (:hash p))) (string? (:key p)))) pairs))
        (is (>= (count leaves) 8) (str (count leaves) " value blobs"))
        (is (every? (fn [l] (= 64 (count (:band l)))) leaves))))
    (testing "the kinds the corpus covers"
      (is (every? (set (map :kind (mapcat :blocks rows)))
                  [:map-root :hamt-node :vec-root :vec-node :list-root :list-node :set-root :value])))
    (testing "a set root's key is its SHA XOR 0xEE.. (WIRE.md §7)"
      (is (some :set-root? rows)))
    ;; ExtCID v3: a list node holds every element by slot (A3's list ruling; FORMAT.md §2.4 J, collections hold blocks),
    ;; so a list holding a collection ports with the collection's blocks. v2 refused it: its list node held a copy, which
    ;; the adopt row cannot rebuild (vs.net.walk still refuses that copy form, list-value-portable!).
    (testing "a list holding a collection is portable, the collection's root among its blocks (v3: elements by slot)"
      (is (some (fn [r] (and (= "list-mixed" (:name r)) (true? (:portable? r))
                             (some (fn [b] (= :vec-root (:kind b))) (:blocks r))))
                rows)))))
