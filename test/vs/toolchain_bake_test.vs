(ns toolchain-bake-test
  "vs.toolchain.bake, the cut baker (vs/toolchain/README.md), pinned piece by piece: its LEB128 and JSON writers, its
   binding digest, its literal-def reader, its index sort, its alias spans and its view of a module through the reader
   (vs.toolchain.wasm). The whole bake's gate is vs/toolchain/bake-cut's: the cut, its names, its sealed table and its
   manifest byte-identical to the JS bake's. The inputs are read relative to the working directory: the suite runs
   from the repository root (vs/.vs-test-receipt.json), and from vs/ too."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bake :as bake]
            [vs.file :as file]))

(defn- input [f]
  (try (file/read-file (str "vs/src/vs/kernel/wasm/" f))
       (catch Exception e (file/read-file (str "src/vs/kernel/wasm/" f)))))

(bake/init-bytes!)

(defn- bytes-of [s] (mapv (fn [i] (.charCodeAt s i)) (range (.-length s))))   ;; the bytes of s

(deftest leb128
  (is (= [229 142 38] (bytes-of (bake/uleb 624485))))
  (is (= [255 255 255 127] (bytes-of (bake/uleb 268435455))))
  (is (= [192 187 120] (bytes-of (bake/sleb -123456))))
  (is (= [0] (bytes-of (bake/sleb 0))))
  (is (= [127] (bytes-of (bake/sleb -1))))
  (is (= [128 1] (bytes-of (bake/sleb 128)))))

(deftest json
  (testing "JSON.stringify(v, null, 2)'s layout: keys in order, two spaces a level, {} and [] when empty"
    (is (= "{\n  \"a\": 1,\n  \"b\": [\n    true,\n    null\n  ],\n  \"c\": {}\n}"
           (bake/json-text [:object "a" 1 "b" [true nil] "c" [:object]] ""))))
  (is (= "\"q\\\"\\\\\\n\"" (bake/json-text "q\"\\\n" ""))))

(deftest binding-digest
  (testing "FNV-1a-64 of \"abc\" is 0xe71fa2190541574b, as [lo hi]; parts hash as one stream"
    (is (= [88168267 3877610009] (bake/fnv64 ["abc"])))
    (is (= [88168267 3877610009] (bake/fnv64 ["a" "bc"])))))

(deftest literal-defs
  (testing "a line-leading (def NAME <int>) or (def NAME (atom <int>)), plain ones first; a negative hex is 0"
    (is (= [["a.b/x" 12 false] ["a.b/h" 31 false] ["a.b/n" -7 false] ["a.b/nh" 0 false] ["a.b/at" 5 true]]
           (vec (bake/def-literal-forms (str "(ns a.b)\n(def x 12)\n(def h 0x1F )\n(def m (foo))\n(def at (atom 5))\n"
                                             "(def n -7)\n  (def indented 1)\n(def nh -0x10)\n")))))))

(deftest index-sort
  (let [order (fn [v] (let [o (bake/sort-indices (fn [i j] (< (nth v i) (nth v j))) (count v))] (mapv (fn [k] (aget o k)) (range (count v)))))]
    (is (= [2 0 3 1] (order [30 50 10 40])))
    (testing "stable: equal keys keep their order"
      (is (= [1 3 0 2] (order [2 1 2 1]))))))

(deftest alias-spans
  (is (= [[8 4]] (bake/alias-spans "vs.core/conj")))
  (is (= [[8 7] [11 4]] (bake/alias-spans "vs.core/vs-conj")))
  (testing "past -c2-, the tail with its trailing digits cut one by one"
    (is (= [[8 8] [12 4] [12 3]] (bake/alias-spans "vs.core/-c2-nth2")))))

(defn- section [id payload] (bake/join-bytes [(bake/byte-str id) (bake/uleb (.-length payload)) payload]))
(defn- named [s] (bake/join-bytes [(bake/uleb (.-length s)) s]))
(defn- i32c [v] (bake/join-bytes [(bake/byte-str 65) (bake/sleb v)]))
(defn- code [parts] (let [b (bake/join-bytes parts)] (bake/join-bytes [(bake/uleb (.-length b)) b])))

(def census-module
  "imports u.C1 (cid capture) · u.f3 (name a b c) · h.c1 (receiver name arg); a/hand hands a closure to h.c1 \"then\";
   a/ret returns the closure its then-branch mints, through a local; a/unk mints cid 999 (unnamed), hands it to u.f3
   under name 400 (unnamed), and mints again only in dead code"
  (bake/join-bytes
   [(bake/bytes-of-ints [0 97 115 109 1 0 0 0])
    (section 1 (bake/join-bytes [(bake/uleb 4) (bake/bytes-of-ints [96 2 127 127 1 127]) (bake/bytes-of-ints [96 4 127 127 127 127 1 127])
                                 (bake/bytes-of-ints [96 3 127 127 127 1 127]) (bake/bytes-of-ints [96 0 1 127])]))
    (section 2 (bake/join-bytes [(bake/uleb 3) (named "u") (named "C1") (bake/bytes-of-ints [0 0]) (named "u") (named "f3")
                                 (bake/bytes-of-ints [0 1]) (named "h") (named "c1") (bake/bytes-of-ints [0 2])]))
    (section 3 (bake/bytes-of-ints [3 3 3 3]))
    (section 7 (bake/join-bytes [(bake/uleb 3) (named "a/hand") (bake/bytes-of-ints [0 3]) (named "a/ret") (bake/bytes-of-ints [0 4])
                                 (named "a/unk") (bake/bytes-of-ints [0 5])]))
    (section 10 (bake/join-bytes
                 [(bake/uleb 3)
                  (code [(bake/bytes-of-ints [0]) (i32c 0) (i32c 200) (i32c 100) (i32c 7) (bake/bytes-of-ints [16 0 16 2 11])])
                  (code [(bake/bytes-of-ints [1 1 127]) (i32c 1) (bake/bytes-of-ints [4 127]) (i32c 300) (i32c 0)
                         (bake/bytes-of-ints [16 0 5]) (i32c 0) (bake/bytes-of-ints [11 34 0 26 32 0 11])])
                  (code [(bake/bytes-of-ints [0]) (i32c 400) (i32c 1) (i32c 2) (i32c 999) (i32c 0) (bake/bytes-of-ints [16 0 16 1 26 2 64 12 0])
                         (i32c 300) (i32c 0) (bake/bytes-of-ints [16 0 26 11]) (i32c 0) (bake/bytes-of-ints [11])])]))]))

(deftest census
  (let [m (bake/read-module "census" census-module false)
        t (bake/callee-table [["300" "c300cid"] ["100" "c100cid"] ["0300" "not a spelling"] ["200" "then"]])
        none (fn [key np nm] false)]
    (testing "the callee table: ascending by offset, a key that is not its offset's decimal spelling dropped"
      (is (= 3 (:n t)))
      (is (= ["c100cid" "then" "c300cid"] (mapv (fn [k] (aget (:names t) k)) (range 3))))
      (let [t2 (bake/callee-table [["7" "seven"] ["-5" "neg"] ["-0" "not a spelling"]])]
        (is (= ["neg" "seven"] (mapv (fn [k] (aget (:names t2) k)) (range (:n t2)))))))
    (testing "rows in first-mint order; a host handoff with its callee's row; a then-branch closure through a local
              returned; an unnamed cid and an unnamed callee; nothing minted in dead code"
      (is (= {:rows [["c100cid" "u.C1"] ["c300cid" "u.C1"] ["?@999" "u.C1"]] :mints [[0 3] [1 4] [2 5]]
              :hosts [[0 2 1] [2 1 -1]] :rets [[1 4]]}
             (bake/cid-census m t [1 0 0] none))))
    (testing "an armed callee (its leg routes the name to a member) and an import resolved in-module are not handoffs"
      (is (= [[2 1 -1]] (:hosts (bake/cid-census m t [1 0 0] (fn [key np nm] (and (= key "h.c1") (= np 3) (= nm "then")))))))
      (is (= [[0 2 1]] (:hosts (bake/cid-census m t [1 2 0] none))))))
  (testing "a cid prints its first eight UTF-16 units: two a character past U+FFFF, U+FFFD for one the cut halves"
    (is (= "abcdefgh" (bake/cid-prefix "abcdefghij")))
    (is (= "?@null" (bake/cid-prefix "?@null")))
    (is (= "λμνξοπρσ" (bake/cid-prefix "λμνξοπρστυ")))
    (is (= "€€€€€€€€" (bake/cid-prefix "€€€€€€€€€€")))
    (is (= "abcdef𝔵" (bake/cid-prefix "abcdef𝔵hijk")))
    (is (= (str "abcdefg" (char 65533)) (bake/cid-prefix "abcdefg𝔵hijk"))))
  (testing "the RESULT-ABI dispositions: 15 rows, every one member; an unknown member has none"
    (is (= 15 (count bake/result-abi-dispositions)))
    (is (every? (fn [r] (= "member" (nth r 2))) bake/result-abi-dispositions))
    (is (= "member" (bake/disposition "vs.core/vs-comp")))
    (is (nil? (bake/disposition "vs.core/vs-fake")))))

(deftest module-view
  (let [kn (bake/read-module "kernel" (input "kernel.wasm") true)]
    ;; the TREE's kernel.wasm (`input`), so these move with each kernel landing: 1,011 bodies until F13b's three seal
    ;; helpers (47fdbc98), 1,014 on 08794ee1 (sim-fixes-3 F13c), 1,015 with hm_assoc_mut_off (transient maps and sets,
    ;; f0791fe9), 1,018 with the write window's class-15 birth stamps (alloc.vs c15_stamp, alloc_c15_birth_ge; retire.vs
    ;; retire_blob_fresh, the one new export: 936832e6), 1,020 with the retire's right-edge and plain-scalar helpers
    ;; (retire.vs rt_vec_right_edge, rt_plain_scalar, neither exported: ea734e4d), 1,022 with a hash-map node past the
    ;; largest bitmap class taking a class-15 block (hamt.vs node_class, alloc_node, neither exported: 0712b7ac), 1,023
    ;; with the region walks stepping over a host-mapped foreign run (alloc.vs foreign_skip, not exported: f28ab8f73),
    ;; 1,128 with the aegis work's kernel crypto merged (007d6c39: field_bn254 / poseidon2 / merkle / the KW4 serializer and the
    ;; KD / KR / RB fixes; +105 bodies) — 559 exports: +23 (the seal mode, crypto_consts_ensure, the Merkle work block,
    ;; frontier and sidecar openings, nullifier scopes, the p384 sponge, pos_hash_n / pos_digest384,
    ;; vec_leaf_state_copy), pos_merkle_root gone (MEASURED on the rebuilt kernel, the aegis integration bake), 1,793
    ;; bodies / 957 exports on the extcid v3 B0 kernel (ac84c1de00; MEASURED here with wasm-objdump: Function count
    ;; 1793, Export count 957), 1,796 bodies / 959 exports on the kernel the main merges built (b2a50b95f0f5ea95;
    ;; MEASURED here with wasm-objdump: Function count 1796, Export count 959 — the two new exports are main's claim_regions,
    ;; b600a11660, and retire_diff_count, 6eb7754c4f). Since the native-call dispatch table (7bc51fc801) the kernel carries a table and an elem
    ;; section, which the bake reads with `tables?` true (bake.vs read-module's kernel row): this read is the bake's own
    ;; — with false it threw "bake: kernel: table/elem present — unsupported by the boot bake" (WALLED at run, form
    ;; 432, MEASURED).
    ;; fixtures/kernel.facts is the frozen 1,011-body fixture's (vs/toolchain/fixtures/kernel.wasm, the reader's
    ;; parity corpus), not this file's.
    (testing "kernel.wasm through the reader: 1,796 bodies, no function import, 959 exports"
      (is (= 0 (bake/n-imports kn)))
      (is (= 1796 (bake/n-bodies kn)))
      (is (= 959 (count (:exports kn))))
      (is (= ["size_to_class" 1] (first (bake/func-exports kn)))))
    (testing "a rewrite that changes nothing gives the body's bytes back"
      (is (every? (fn [d] (= (bake/body kn d) (bake/rewrite-body kn d (fn [kind v] nil)))) (range 20)))))
  (testing "an import that is neither a function nor the memory (here a global) is refused, as the JS bake refuses it"
    (is (= "bake: g: import kind 3 unsupported here"
           (try (bake/read-module "g" (bake/join-bytes [(bake/bytes-of-ints [0 97 115 109 1 0 0 0])
                                                        (section 2 (bake/join-bytes [(bake/uleb 1) (named "env") (named "g")
                                                                                     (bake/bytes-of-ints [3 127 0])]))])
                                  false)
                nil
                (catch Exception e (ex-message e)))))))
